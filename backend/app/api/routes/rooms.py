"""
Multiplayer Quiz Room endpoints.

Authenticated (requires JWT):
  POST   /api/v1/rooms                    — host creates a room
  GET    /api/v1/rooms/{code}             — get room + players
  POST   /api/v1/rooms/{code}/invite      — host invites followers (sends push notifications)
  POST   /api/v1/rooms/{code}/start       — host starts the room (generates questions)
  POST   /api/v1/rooms/{code}/join        — authenticated user joins by code
  POST   /api/v1/rooms/{code}/answer      — authenticated player submits an answer
  POST   /api/v1/rooms/{code}/complete    — mark room completed (host only)

Public (no JWT — identified by share_token / guest_player_token):
  GET    /api/v1/rooms/guest/{share_token}         — get room info for guests
  POST   /api/v1/rooms/guest/{share_token}/join    — guest joins with a name
  POST   /api/v1/rooms/guest/answer                — guest submits an answer
"""
from __future__ import annotations

import asyncio
import logging
import uuid
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from google.genai import errors as genai_errors
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services import question_bank
from app.services.plan_enforcement import can_verify_questions, get_plan_limits
from app.services.ai_generator.generator import (
    _shuffle_mcq_options,
    generate_mcqs,
    generate_mcqs_from_topic,
)

logger = logging.getLogger(__name__)
router = APIRouter()

_BASE_URL = "https://app.examsaverapp.com"   # update if your domain differs


# ── Schemas ───────────────────────────────────────────────────────────────────

class CreateRoomRequest(BaseModel):
    topic: Optional[str] = None
    material_id: Optional[str] = None
    material_title: Optional[str] = None
    # Pin the room to one saved quiz: its questions are served verbatim, with
    # no bank draw and no regeneration — friends take the exact quiz shared.
    study_set_id: Optional[str] = None
    question_count: int = 5
    time_per_question: int = 15
    max_players: int = 20


class InviteRequest(BaseModel):
    invitee_ids: list[str]


class StartRoomRequest(BaseModel):
    code: str  # path param repeated in body so the start endpoint is self-contained


class AnswerRequest(BaseModel):
    player_id: str          # quiz_room_players.id for the current user
    question_index: int
    selected_index: int
    time_taken_ms: int
    time_limit_seconds: int


class GuestJoinRequest(BaseModel):
    guest_name: str


class GuestAnswerRequest(BaseModel):
    guest_player_token: str  # returned by /guest/{token}/join
    question_index: int
    selected_index: int
    time_taken_ms: int
    time_limit_seconds: int


# ── Helpers ───────────────────────────────────────────────────────────────────

def _calc_points(is_correct: bool, time_taken_ms: int, time_limit_seconds: int) -> int:
    if not is_correct:
        return 0
    base = 100
    penalty = int((time_taken_ms / 1000) / time_limit_seconds * 50)
    return max(10, min(100, base - penalty))


async def _get_room_by_code(code: str, sb):
    room = await _first_row(
        sb.table("quiz_rooms").select("*").eq("code", code),
        context=f"quiz room by code {code}",
    )
    if not room:
        raise HTTPException(404, "Room not found")
    return room


async def _get_room_by_id(room_id: str, sb):
    room = await _first_row(
        sb.table("quiz_rooms").select("*").eq("id", room_id),
        context=f"quiz room by id {room_id}",
    )
    if not room:
        raise HTTPException(404, "Room not found")
    return room


async def _get_my_player(room_id: str, user_id: str, sb):
    return await _first_row(
        sb.table("quiz_room_players")
        .select("*")
        .eq("room_id", room_id)
        .eq("user_id", user_id),
        context=f"quiz room player room={room_id} user={user_id}",
    )


async def _first_row(query, *, context: str):
    """Return the first row from a select query, even if the client returns no response object."""
    res = await query.limit(1).execute()
    if res is None:
        logger.warning("Supabase query returned no response for %s", context)
        return None

    data = getattr(res, "data", None)
    if isinstance(data, list):
        return data[0] if data else None
    return data


# Fire-and-forget bank writes; asyncio only weakly references tasks.
_bank_tasks: set[asyncio.Task] = set()


async def _get_room_subject(material_id: str, sb) -> Optional[str]:
    """Subject name of a room's source material — a bank retrieval key."""
    try:
        result = await sb.table("materials") \
            .select("subjects(name)") \
            .eq("id", material_id) \
            .single() \
            .execute()
        subject = (result.data or {}).get("subjects")
        return (subject or {}).get("name") if isinstance(subject, dict) else None
    except Exception:
        return None


def _bank_room_questions(
    questions: list,
    *,
    user_id: Optional[str],
    material_id: Optional[str],
    subject: Optional[str],
) -> None:
    """Contribute freshly generated room questions to the shared bank."""
    task = asyncio.create_task(asyncio.to_thread(
        question_bank.ingest_mcqs,
        questions,
        user_id=user_id,
        material_id=material_id,
        subject=subject,
    ))
    _bank_tasks.add(task)
    task.add_done_callback(_bank_tasks.discard)


async def _generate_and_store_questions(room: dict, sb) -> None:
    """Serve room questions from the shared bank, falling back to Gemini.

    The bank is tried first: if it can cover the room, the model is never
    called. Anything generated on the fallback path is contributed back, so
    the bank's coverage improves with use.

    Idempotent and race-safe: if questions already exist (e.g. they were
    pre-generated in the background while the lobby filled up), the model is
    not called again. The final write upserts on (room_id, index) and ignores
    duplicates, so a background pre-generation and a synchronous `/start`
    fallback racing each other can never produce a doubled question set.
    """
    material_id = room.get("material_id")
    topic = room.get("topic")
    count = room["question_count"]
    room_id = room["id"]

    # Already generated? Skip the (slow) model call entirely.
    existing = (
        await sb.table("quiz_room_questions")
        .select("id", count="exact")
        .eq("room_id", room_id)
        .execute()
    )
    if (existing.count or 0) >= count:
        return

    host_id = room.get("host_id")

    # Room pinned to a saved quiz? Serve those exact questions — the whole
    # point of sharing a quiz as a challenge is that friends take *that* quiz.
    if room.get("study_set_id"):
        pinned = await _questions_from_study_set(room["study_set_id"], count, sb)
        if pinned is not None:
            await _store_room_questions(room_id, pinned, sb)
            return
        # Set vanished between create and start — fall through to the
        # bank/generation path so the room still works.
        logger.warning(
            "Room %s pinned set %s missing; regenerating",
            room_id, room["study_set_id"],
        )

    if not material_id and not topic:
        raise HTTPException(400, "Room has neither a topic nor a material")

    subject = await _get_room_subject(material_id, sb) if material_id else None

    # Serve from the shared question bank when it can cover the room. This
    # skips the model entirely — no latency, no quota, no 503.
    #
    # When material_id is set, the draw is scoped to that exact document (see
    # migration 061) — subject/topic and exclude_user_id are ignored for that
    # branch, so a material-backed room can never mix in another material's
    # (or another user's) questions. Only topic-only rooms with no source
    # document use the broader subject/topic pooling, where the host's own
    # contributions are excluded so they aren't re-served questions they've
    # already practised.
    questions = await asyncio.to_thread(
        question_bank.draw_mcqs,
        count,
        topic=topic,
        subject=subject,
        exclude_user_id=host_id,
        material_id=material_id,
    )

    if len(questions) >= count:
        logger.info("Room %s served %d questions from the bank", room_id, count)
        questions = questions[:count]
    else:
        # Questions are the host's to fund — gate the critic on their plan.
        verify = can_verify_questions(await get_plan_limits(host_id, sb)) if host_id else False

        try:
            if material_id:
                mat = (
                    await sb.table("materials")
                    .select("raw_text, status")
                    .eq("id", material_id)
                    .single()
                    .execute()
                )
                row = mat.data
                if not row or row["status"] != "ready":
                    raise HTTPException(409, "Material is not ready yet")
                questions = await generate_mcqs(
                    row["raw_text"], count, material_id=material_id,
                    user_id=host_id, verify=verify,
                )
            else:
                questions = await generate_mcqs_from_topic(
                    topic, count, user_id=host_id, verify=verify,
                )
        except HTTPException:
            raise
        except genai_errors.APIError as exc:
            logger.error("Gemini error generating room questions: %s", exc)
            raise HTTPException(502, f"AI generation failed: {exc}")

        # Newly generated — contribute them back so the next room can reuse them.
        _bank_room_questions(
            questions,
            user_id=host_id,
            material_id=material_id,
            subject=subject or topic,
        )

    await _store_room_questions(room_id, questions, sb)


async def _questions_from_study_set(
    study_set_id: str, count: int, sb
) -> Optional[list]:
    """The saved quiz's MCQs, capped at the room's question count.

    Returns None if the set no longer exists or holds no usable questions,
    so the caller can fall back to generation.
    """
    resp = await sb.table("study_sets") \
        .select("type, items") \
        .eq("id", study_set_id) \
        .maybe_single() \
        .execute()
    row = getattr(resp, "data", None)
    if not row or row.get("type") != "mcq":
        return None
    items = row.get("items") or []
    questions = [
        # Copy before shuffling — the study set's own rows must keep the
        # option order the owner practised with.
        dict(q) for q in items
        if isinstance(q, dict) and q.get("question") and q.get("options")
    ]
    # Sets saved before the generator learned to shuffle have the correct
    # answer parked at option A; re-rolling positions also stops the host
    # winning on remembered positions rather than knowledge.
    return _shuffle_mcq_options(questions[:count]) or None


async def _store_room_questions(room_id: str, questions: list, sb) -> None:
    rows = [
        {
            "room_id": room_id,
            "index": i,
            "question": q["question"],
            "options": q["options"],
            "correct_index": q["correct_index"],
            "explanation": q.get("explanation", ""),
            "reference": q.get("reference"),
        }
        for i, q in enumerate(questions)
    ]
    await sb.table("quiz_room_questions").upsert(
        rows, on_conflict="room_id,index", ignore_duplicates=True
    ).execute()


async def _pregenerate_room_questions(room_id: str) -> None:
    """Best-effort background generation so `/start` becomes an instant flip.

    Scheduled right after the create-room response is sent, this overlaps the
    (usually multi-second) model call with the lobby wait. Any failure is
    logged and swallowed — `/start` regenerates synchronously as a fallback.
    """
    try:
        sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
        room = await _get_room_by_id(room_id, sb)
        await _generate_and_store_questions(room, sb)
    except Exception:
        logger.exception("Pre-generation of room questions failed for room %s", room_id)


# ── Authenticated endpoints ───────────────────────────────────────────────────

@router.post("")
async def create_room(
    req: CreateRoomRequest,
    background_tasks: BackgroundTasks,
    current_user: AuthUser = Depends(get_current_user),
):
    """Host creates a new quiz room and is automatically added as the first player."""
    if not req.topic and not req.material_id and not req.study_set_id:
        raise HTTPException(400, "Provide a topic, a material_id, or a study_set_id")
    if req.topic and (req.material_id or req.study_set_id):
        raise HTTPException(400, "Provide either a topic or a material/saved quiz, not both")
    if req.question_count < 1 or req.question_count > 20:
        raise HTTPException(400, "question_count must be between 1 and 20")
    if req.time_per_question < 5 or req.time_per_question > 60:
        raise HTTPException(400, "time_per_question must be between 5 and 60 seconds")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Pinned saved quiz: verify it's the host's own MCQ set and cap the
    # question count at what the set actually holds.
    question_count = req.question_count
    if req.study_set_id:
        set_resp = await sb.table("study_sets") \
            .select("type, items, material_id, materials(user_id)") \
            .eq("id", req.study_set_id) \
            .maybe_single() \
            .execute()
        set_row = getattr(set_resp, "data", None)
        if not set_row:
            raise HTTPException(404, "Saved quiz not found")
        if (set_row.get("materials") or {}).get("user_id") != current_user.id:
            raise HTTPException(403, "Access denied")
        if set_row.get("type") != "mcq":
            raise HTTPException(400, "Only multiple-choice quizzes can be shared as a challenge")
        set_size = len(set_row.get("items") or [])
        if set_size == 0:
            raise HTTPException(422, "This saved quiz has no questions")
        question_count = min(question_count, set_size)
        # The set decides the material; ignore any mismatched client value.
        req.material_id = set_row["material_id"]

    # Verify material ownership if material-based
    if req.material_id:
        mat = (
            await sb.table("materials")
            .select("user_id, status, title")
            .eq("id", req.material_id)
            .maybe_single()
            .execute()
        )
        if not mat.data:
            raise HTTPException(404, "Material not found")
        if mat.data["user_id"] != current_user.id:
            raise HTTPException(403, "Access denied")
        if mat.data["status"] != "ready":
            raise HTTPException(409, f"Material is not ready (status: {mat.data['status']})")
        material_title = req.material_title or mat.data.get("title", "")
    else:
        material_title = None

    # Create room (DB auto-generates code and share_token)
    room_id = str(uuid.uuid4())
    room_payload = {
        "id": room_id,
        "host_id": current_user.id,
        "question_count": question_count,
        "time_per_question": req.time_per_question,
        "max_players": req.max_players,
    }
    if req.topic:
        room_payload["topic"] = req.topic
    if req.material_id:
        room_payload["material_id"] = req.material_id
    if req.study_set_id:
        room_payload["study_set_id"] = req.study_set_id
    if material_title:
        room_payload["material_title"] = material_title

    try:
        await sb.table("quiz_rooms").insert(room_payload).execute()
    except Exception as exc:
        logger.exception("Failed to insert quiz_room: %s", exc)
        raise HTTPException(500, f"Could not create room: {exc}")

    room = await _get_room_by_id(room_id, sb)

    # Fetch host display name
    profile = await _first_row(
        sb.table("profiles")
        .select("display_name, avatar_url")
        .eq("id", current_user.id),
        context=f"profile lookup for room host {current_user.id}",
    )
    host_name = profile.get("display_name", "Host") if profile else "Host"
    host_avatar = profile.get("avatar_url") if profile else None

    # Add host as first player
    try:
        await sb.table("quiz_room_players").insert({
            "room_id": room["id"],
            "user_id": current_user.id,
            "display_name": host_name,
            "avatar_url": host_avatar,
        }).execute()
    except Exception as exc:
        logger.exception("Failed to insert host into quiz_room_players: %s", exc)
        raise HTTPException(500, f"Could not add host as player: {exc}")

    # Kick off question generation now so it overlaps the lobby wait — by the
    # time the host taps Start, the questions are usually already stored and
    # `/start` is just a status flip.
    background_tasks.add_task(_pregenerate_room_questions, room["id"])

    share_url = f"{_BASE_URL}/room/{room['share_token']}"
    return {
        "id": room["id"],
        "code": room["code"],
        "share_token": room["share_token"],
        "share_url": share_url,
        "status": room["status"],
    }


@router.post("/{code}/invite")
async def invite_to_room(
    code: str,
    req: InviteRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Host invites one or more followers into a lobby room and pushes a notification to each."""
    from app.services.notification_service import send_notification

    if not req.invitee_ids:
        return {"invited": 0}

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)

    if room["host_id"] != current_user.id:
        raise HTTPException(403, "Only the host can invite people")
    if room["status"] != "lobby":
        raise HTTPException(409, "Room is no longer accepting invites")

    # Fetch host display name once
    host_profile = (
        await sb.table("profiles")
        .select("display_name")
        .eq("id", current_user.id)
        .single()
        .execute()
    )
    host_name = host_profile.data.get("display_name", "Someone") if host_profile.data else "Someone"
    topic = room.get("material_title") or room.get("topic") or "a quiz"

    # Deduplicate and exclude the host themselves
    unique_ids = list({uid.strip() for uid in req.invitee_ids if uid.strip() and uid.strip() != current_user.id})

    # Upsert invite rows (ignore duplicates)
    invite_rows = [
        {
            "room_id": room["id"],
            "inviter_id": current_user.id,
            "invitee_id": invitee_id,
        }
        for invitee_id in unique_ids
    ]
    if invite_rows:
        await sb.table("quiz_room_invites").upsert(
            invite_rows,
            on_conflict="room_id,invitee_id",
            ignore_duplicates=True,
        ).execute()

    # Fire push notifications — fetch FCM tokens for all invitees in one query
    tokens_res = (
        await sb.table("device_tokens")
        .select("user_id, token")
        .in_("user_id", unique_ids)
        .execute()
    )
    # Group tokens by user_id so we respect per-user notification preferences later
    user_tokens: dict[str, list[str]] = {}
    for row in tokens_res.data or []:
        user_tokens.setdefault(row["user_id"], []).append(row["token"])

    sent = 0
    for invitee_id in unique_ids:
        for token in user_tokens.get(invitee_id, []):
            ok = await send_notification(
                token=token,
                title=f"{host_name} challenged you!",
                body=f"{host_name} invited you to a quiz on \"{topic}\"",
                data={
                    "type": "room_invite",
                    "route": f"/room/lobby/{room['code']}?join=1",
                    "room_code": room["code"],
                },
            )
            if ok:
                sent += 1

    return {"invited": len(unique_ids), "notifications_sent": sent}


@router.get("/{code}")
async def get_room(
    code: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Get room state, players, and (if active/completed) questions."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)
    room_id = room["id"]

    # Ensure caller is the host or a player
    player = await _get_my_player(room_id, current_user.id, sb)
    if not player and room["host_id"] != current_user.id:
        raise HTTPException(403, "You are not part of this room")

    players_res = (
        await sb.table("quiz_room_players")
        .select("*")
        .eq("room_id", room_id)
        .order("score", desc=True)
        .execute()
    )
    players = players_res.data or []

    questions = []
    if room["status"] in ("active", "completed"):
        q_res = (
            await sb.table("quiz_room_questions")
            .select("*")
            .eq("room_id", room_id)
            .order("index")
            .execute()
        )
        questions = q_res.data or []

    return {
        "room": room,
        "players": players,
        "questions": questions,
        "my_player_id": player["id"] if player else None,
    }


@router.post("/{code}/join")
async def join_room(
    code: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Authenticated user joins a room by its code."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)
    joined_at = datetime.now(timezone.utc).isoformat()

    if room["status"] != "lobby":
        raise HTTPException(409, f"Room is already {room['status']} — you can no longer join")

    # Already in the room?
    existing = await _get_my_player(room["id"], current_user.id, sb)
    if existing:
        await sb.table("quiz_room_invites").update({
            "status": "joined",
            "joined_at": joined_at,
        }).eq("room_id", room["id"]).eq("invitee_id", current_user.id).execute()
        return {"player_id": existing["id"], "room": room}

    # Check capacity
    count_res = (
        await sb.table("quiz_room_players")
        .select("id", count="exact")
        .eq("room_id", room["id"])
        .execute()
    )
    if (count_res.count or 0) >= room["max_players"]:
        raise HTTPException(409, "Room is full")

    profile = await _first_row(
        sb.table("profiles")
        .select("display_name, avatar_url")
        .eq("id", current_user.id),
        context=f"profile lookup for room join {current_user.id}",
    )
    display_name = profile.get("display_name", "Player") if profile else "Player"
    avatar_url = profile.get("avatar_url") if profile else None

    player_id = str(uuid.uuid4())
    try:
        await sb.table("quiz_room_players").insert({
            "id": player_id,
            "room_id": room["id"],
            "user_id": current_user.id,
            "display_name": display_name,
            "avatar_url": avatar_url,
        }).execute()
    except Exception as exc:
        logger.exception("Failed to insert player into quiz_room_players: %s", exc)
        existing = await _get_my_player(room["id"], current_user.id, sb)
        if existing:
            return {"player_id": existing["id"], "room": room}
        raise HTTPException(500, f"Could not join room: {exc}")

    await sb.table("quiz_room_invites").update({
        "status": "joined",
        "joined_at": joined_at,
    }).eq("room_id", room["id"]).eq("invitee_id", current_user.id).execute()

    return {"player_id": player_id, "room": room}


@router.post("/{code}/start")
async def start_room(
    code: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Host starts the room — generates questions and flips status to 'active'."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)

    if room["host_id"] != current_user.id:
        raise HTTPException(403, "Only the host can start the room")
    if room["status"] != "lobby":
        raise HTTPException(409, f"Room is already {room['status']}")

    # Check at least 1 player beyond the host
    count_res = (
        await sb.table("quiz_room_players")
        .select("id", count="exact")
        .eq("room_id", room["id"])
        .execute()
    )
    if (count_res.count or 0) < 2:
        raise HTTPException(409, "Need at least one other player to start")

    # Generate and store questions (raises HTTPException on failure)
    await _generate_and_store_questions(room, sb)

    # Flip room to active
    started_at = datetime.now(timezone.utc).isoformat()
    await sb.table("quiz_rooms").update({
        "status": "active",
        "started_at": started_at,
    }).eq("id", room["id"]).eq("status", "lobby").execute()

    current_room = await _get_room_by_id(room["id"], sb)
    if current_room["status"] != "active":
        raise HTTPException(409, "Room was already started by another request")

    return {"ok": True, "started_at": current_room.get("started_at") or started_at}


@router.post("/{code}/answer")
async def submit_answer(
    code: str,
    req: AnswerRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Authenticated player submits an answer."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)

    if room["status"] != "active":
        raise HTTPException(409, "Room is not active")

    # Verify the player_id belongs to this user in this room
    player = await _first_row(
        sb.table("quiz_room_players")
        .select("id, score")
        .eq("id", req.player_id)
        .eq("room_id", room["id"])
        .eq("user_id", current_user.id),
        context=f"submit answer player lookup room={room['id']} player={req.player_id}",
    )
    if not player:
        raise HTTPException(403, "Player record not found for this user in this room")

    # Idempotency — ignore duplicate submissions
    existing = await _first_row(
        sb.table("quiz_room_answers")
        .select("id")
        .eq("room_id", room["id"])
        .eq("player_id", req.player_id)
        .eq("question_index", req.question_index),
        context=f"duplicate room answer lookup room={room['id']} player={req.player_id} question={req.question_index}",
    )
    if existing:
        return {"ok": True, "duplicate": True}

    # Fetch the correct answer
    q_res = (
        await sb.table("quiz_room_questions")
        .select("correct_index")
        .eq("room_id", room["id"])
        .eq("index", req.question_index)
        .single()
        .execute()
    )
    is_correct = req.selected_index == q_res.data["correct_index"]
    points = _calc_points(is_correct, req.time_taken_ms, req.time_limit_seconds)

    await sb.table("quiz_room_answers").insert({
        "room_id": room["id"],
        "player_id": req.player_id,
        "question_index": req.question_index,
        "selected_index": req.selected_index,
        "is_correct": is_correct,
        "time_taken_ms": req.time_taken_ms,
        "points": points,
    }).execute()

    # Update cumulative score on the player row (drives live leaderboard via Realtime)
    await sb.rpc("refresh_room_player_score", {"p_player_id": req.player_id}).execute()

    return {"ok": True, "is_correct": is_correct, "points": points}


@router.post("/{code}/complete")
async def complete_room(
    code: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Host explicitly marks the room as completed and finalises ranks."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)

    if room["host_id"] != current_user.id:
        raise HTTPException(403, "Only the host can complete the room")
    if room["status"] not in ("active", "lobby"):
        raise HTTPException(409, f"Room is already {room['status']}")

    from datetime import datetime, timezone
    completed_at = datetime.now(timezone.utc).isoformat()

    await sb.table("quiz_rooms").update({
        "status": "completed",
        "completed_at": completed_at,
    }).eq("id", room["id"]).execute()

    await sb.rpc("finalize_room_ranks", {"p_room_id": room["id"]}).execute()

    return {"ok": True, "completed_at": completed_at}


@router.post("/{code}/cancel")
async def cancel_room(
    code: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Host cancels a room that hasn't started yet (e.g. nobody joined).

    Reuses the existing 'expired' status — the quiz_rooms CHECK constraint
    allows only lobby/active/completed/expired, and an expired room is already
    treated as terminal everywhere (unjoinable invites, dropped from the
    resumable list), so no schema migration is needed.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _get_room_by_code(code.upper(), sb)

    if room["host_id"] != current_user.id:
        raise HTTPException(403, "Only the host can cancel the room")
    if room["status"] != "lobby":
        raise HTTPException(409, f"Room can't be cancelled once it's {room['status']}")

    await (
        sb.table("quiz_rooms")
        .update({"status": "expired"})
        .eq("id", room["id"])
        .eq("status", "lobby")
        .execute()
    )

    # Best-effort: clear any pending invites so they leave players' inboxes.
    try:
        await (
            sb.table("quiz_room_invites")
            .update({"status": "dismissed"})
            .eq("room_id", room["id"])
            .eq("status", "pending")
            .execute()
        )
    except Exception:
        logger.warning("failed to dismiss invites for cancelled room %s", room["id"])

    return {"ok": True}


# ── Guest (public) endpoints ──────────────────────────────────────────────────

@router.get("/guest/{share_token}")
async def guest_get_room(share_token: str):
    """Return room info for a guest (no auth required)."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _first_row(
        sb.table("quiz_rooms")
        .select("id, code, status, topic, material_title, question_count, time_per_question, started_at")
        .eq("share_token", share_token),
        context=f"guest room lookup share_token={share_token}",
    )
    if not room:
        raise HTTPException(404, "Room not found")

    players_res = (
        await sb.table("quiz_room_players")
        .select("id, display_name, avatar_url, score, rank, finished")
        .eq("room_id", room["id"])
        .order("score", desc=True)
        .execute()
    )

    questions = []
    if room["status"] in ("active", "completed"):
        q_res = (
            await sb.table("quiz_room_questions")
            .select("index, question, options, correct_index, explanation")
            .eq("room_id", room["id"])
            .order("index")
            .execute()
        )
        questions = q_res.data or []

    return {
        "room": room,
        "players": players_res.data or [],
        "questions": questions,
    }


@router.post("/guest/{share_token}/join")
async def guest_join_room(share_token: str, req: GuestJoinRequest):
    """Guest joins a room by its share link — no account needed."""
    guest_name = req.guest_name.strip()
    if not guest_name or len(guest_name) > 30:
        raise HTTPException(400, "guest_name must be 1–30 characters")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    room = await _first_row(
        sb.table("quiz_rooms")
        .select("id, status, max_players")
        .eq("share_token", share_token),
        context=f"guest join room lookup share_token={share_token}",
    )
    if not room:
        raise HTTPException(404, "Room not found")

    if room["status"] != "lobby":
        raise HTTPException(409, f"Room is already {room['status']} — you can no longer join")

    count_res = (
        await sb.table("quiz_room_players")
        .select("id", count="exact")
        .eq("room_id", room["id"])
        .execute()
    )
    if (count_res.count or 0) >= room["max_players"]:
        raise HTTPException(409, "Room is full")

    player_id = str(uuid.uuid4())
    guest_token = str(uuid.uuid4())
    await sb.table("quiz_room_players").insert({
        "id": player_id,
        "room_id": room["id"],
        "guest_name": guest_name,
        "guest_token": guest_token,
        "display_name": guest_name,
    }).execute()
    return {
        "player_id": player_id,
        "guest_token": guest_token,
        "room_id": room["id"],
    }


@router.post("/guest/answer")
async def guest_submit_answer(req: GuestAnswerRequest):
    """Guest submits an answer identified by their personal guest_token."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Identify the guest player
    player = await _first_row(
        sb.table("quiz_room_players")
        .select("id, room_id")
        .eq("guest_token", req.guest_player_token),
        context="guest player lookup by token",
    )
    if not player:
        raise HTTPException(404, "Guest player not found — invalid token")

    room_res = (
        await sb.table("quiz_rooms")
        .select("id, status, question_count")
        .eq("id", player["room_id"])
        .single()
        .execute()
    )
    room = room_res.data
    if room["status"] != "active":
        raise HTTPException(409, "Room is not active")

    # Idempotency
    existing = await _first_row(
        sb.table("quiz_room_answers")
        .select("id")
        .eq("room_id", room["id"])
        .eq("player_id", player["id"])
        .eq("question_index", req.question_index),
        context=f"duplicate guest answer lookup room={room['id']} player={player['id']} question={req.question_index}",
    )
    if existing:
        return {"ok": True, "duplicate": True}

    q_res = (
        await sb.table("quiz_room_questions")
        .select("correct_index")
        .eq("room_id", room["id"])
        .eq("index", req.question_index)
        .single()
        .execute()
    )
    is_correct = req.selected_index == q_res.data["correct_index"]
    points = _calc_points(is_correct, req.time_taken_ms, req.time_limit_seconds)

    await sb.table("quiz_room_answers").insert({
        "room_id": room["id"],
        "player_id": player["id"],
        "question_index": req.question_index,
        "selected_index": req.selected_index,
        "is_correct": is_correct,
        "time_taken_ms": req.time_taken_ms,
        "points": points,
    }).execute()

    await sb.rpc("refresh_room_player_score", {"p_player_id": player["id"]}).execute()

    return {"ok": True, "is_correct": is_correct, "points": points}
