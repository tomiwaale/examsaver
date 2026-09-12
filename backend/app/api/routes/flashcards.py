"""
Flashcard practice endpoints.
POST /api/v1/flashcards/review
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.spaced_repetition import compute_sm2
from app.services.sync_mutations import claim_mutation

router = APIRouter()

# How far back a client may date a review. Offline work is replayed with the
# timestamp of the moment the user actually answered, so the schedule counts
# from there rather than from whenever the queue happened to drain. The bound
# exists because that timestamp comes from the device clock: without it, a phone
# set to 2035 would push a card years out of rotation, and one set to 1999 would
# make every card permanently overdue.
MAX_REVIEW_BACKDATE = timedelta(days=30)


def resolve_reviewed_at(raw: Optional[datetime]) -> datetime:
    """Clamp a client-supplied review time into a range we will honour.

    Anything in the future is treated as now — a clock ahead of ours is never a
    reason to delay a card. Anything older than [MAX_REVIEW_BACKDATE] is pulled
    forward to that floor, which still credits a long-offline session roughly
    where it belongs without letting a wrong clock rewrite the schedule.
    """
    now = datetime.now(timezone.utc)
    if raw is None:
        return now
    if raw.tzinfo is None:
        raw = raw.replace(tzinfo=timezone.utc)
    if raw > now:
        return now
    return max(raw, now - MAX_REVIEW_BACKDATE)


class FlashcardReviewRequest(BaseModel):
    study_set_id: str
    card_id: str
    card_index: Optional[int] = Field(default=None, ge=0)
    rating: Literal["again", "hard", "good", "easy"]
    # The device's local calendar date (YYYY-MM-DD). Streak days are local
    # days, not UTC ones; update_streak() falls back to CURRENT_DATE and
    # clamps anything more than a day off the server date.
    local_date: Optional[str] = None
    # When the user actually answered. Sent by the offline queue so a review
    # taken on a plane is scheduled from then, not from when it synced.
    # Clamped by resolve_reviewed_at() — the device clock is not trusted.
    reviewed_at: Optional[datetime] = None
    # Idempotency key for that same queue: replaying a mutation the server
    # already applied must not award the XP or the streak day twice.
    client_mutation_id: Optional[str] = None


class FlashcardReviewResponse(BaseModel):
    card_id: str
    card_index: int
    rating: Literal["again", "hard", "good", "easy"]
    interval_days: int
    ease_factor: float
    repetitions: int
    reviewed_at: str
    next_review_at: str


@router.post("/review", response_model=FlashcardReviewResponse)
async def review_flashcard(
    req: FlashcardReviewRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    study_set = await _get_owned_flashcard_set(sb, req.study_set_id, current_user.id)
    items = study_set["items"] if isinstance(study_set["items"], list) else []
    card_index, canonical_card_id, normalized_items = _resolve_flashcard(
        items=items,
        requested_card_id=req.card_id,
        requested_card_index=req.card_index,
        study_set_id=req.study_set_id,
    )

    if normalized_items is not None:
        await sb.table("study_sets").update({"items": normalized_items}).eq(
            "id", req.study_set_id
        ).execute()

    current_state_resp = await sb.table("card_reviews").select(
        "interval_days, ease_factor, repetitions, reviewed_at, next_review_at"
    ).eq("user_id", current_user.id).eq("study_set_id", req.study_set_id).eq(
        "card_id", canonical_card_id
    ).maybe_single().execute()

    current_state = _response_data(current_state_resp) or {}

    # Claim the mutation before anything is written. A replay that loses this
    # race has already been applied, so hand back the state it produced rather
    # than scheduling the card a second time.
    first_time = await claim_mutation(
        sb,
        user_id=current_user.id,
        client_mutation_id=req.client_mutation_id,
        kind="flashcard_review",
    )
    if not first_time and current_state:
        return _response_from_state(
            card_id=canonical_card_id,
            card_index=card_index,
            rating=req.rating,
            state=current_state,
        )

    next_state = compute_sm2(
        rating=req.rating,
        prev_repetitions=int(current_state.get("repetitions") or 0),
        prev_ease_factor=float(current_state.get("ease_factor") or 2.5),
        prev_interval_days=int(current_state.get("interval_days") or 0),
        now=resolve_reviewed_at(req.reviewed_at),
    )

    state_payload = {
        "user_id": current_user.id,
        "study_set_id": req.study_set_id,
        "card_id": canonical_card_id,
        "card_index": card_index,
        "rating": req.rating,
        "reviewed_at": next_state.reviewed_at.isoformat(),
        "next_review_at": next_state.next_review_at.isoformat(),
        "interval_days": next_state.interval_days,
        "ease_factor": next_state.ease_factor,
        "repetitions": next_state.repetitions,
    }

    await sb.table("card_reviews").upsert(
        state_payload,
        on_conflict="user_id,study_set_id,card_id",
    ).execute()
    await sb.table("card_review_events").insert(state_payload).execute()
    await sb.rpc(
        "update_streak",
        {"p_user_id": current_user.id, "p_today": req.local_date},
    ).execute()
    await sb.rpc("award_xp", {"p_user_id": current_user.id, "p_amount": 1}).execute()
    await sb.rpc("log_activity", {
        "p_user_id": current_user.id,
        "p_type": "flashcard_completed",
        "p_metadata": {"title": study_set.get("material_title", "")},
    }).execute()

    return FlashcardReviewResponse(
        card_id=canonical_card_id,
        card_index=card_index,
        rating=req.rating,
        interval_days=next_state.interval_days,
        ease_factor=next_state.ease_factor,
        repetitions=next_state.repetitions,
        reviewed_at=next_state.reviewed_at.isoformat(),
        next_review_at=next_state.next_review_at.isoformat(),
    )


def _response_from_state(
    *,
    card_id: str,
    card_index: int,
    rating: str,
    state: dict[str, Any],
) -> FlashcardReviewResponse:
    """Rebuild the response for a review that was already applied."""
    return FlashcardReviewResponse(
        card_id=card_id,
        card_index=card_index,
        rating=rating,
        interval_days=int(state.get("interval_days") or 0),
        ease_factor=float(state.get("ease_factor") or 2.5),
        repetitions=int(state.get("repetitions") or 0),
        reviewed_at=str(state.get("reviewed_at") or ""),
        next_review_at=str(state.get("next_review_at") or ""),
    )


async def _get_owned_flashcard_set(sb, study_set_id: str, user_id: str) -> dict[str, Any]:
    study_set_resp = await sb.table("study_sets").select(
        "id, material_id, type, items"
    ).eq("id", study_set_id).maybe_single().execute()
    study_set = _response_data(study_set_resp)
    if not study_set:
        raise HTTPException(404, "Flashcard set not found")
    if study_set["type"] != "flashcard":
        raise HTTPException(400, "Study set is not a flashcard set")

    material_resp = await sb.table("materials").select("user_id, title").eq(
        "id", study_set["material_id"]
    ).maybe_single().execute()
    material = _response_data(material_resp)
    if not material or material["user_id"] != user_id:
        raise HTTPException(403, "Access denied")

    return {**study_set, "material_title": material.get("title", "")}


def _response_data(response: Any) -> Any:
    return getattr(response, "data", None)


def _resolve_flashcard(
    *,
    items: list[Any],
    requested_card_id: str,
    requested_card_index: Optional[int],
    study_set_id: str,
) -> tuple[int, str, Optional[list[dict[str, Any]]]]:
    for index, raw_item in enumerate(items):
        item = raw_item if isinstance(raw_item, dict) else {}
        if item.get("id") == requested_card_id:
            return index, requested_card_id, None

    if requested_card_index is None or requested_card_index < 0 or requested_card_index >= len(items):
        raise HTTPException(404, "Flashcard not found in this study set")

    raw_item = items[requested_card_index]
    if not isinstance(raw_item, dict):
        raise HTTPException(400, "Flashcard payload is malformed")

    canonical_card_id = raw_item.get("id") or requested_card_id or (
        f"{study_set_id}:{requested_card_index}"
    )
    if raw_item.get("id") == canonical_card_id:
        return requested_card_index, canonical_card_id, None

    normalized_items = [
        dict(item) if isinstance(item, dict) else item
        for item in items
    ]
    normalized_items[requested_card_index]["id"] = canonical_card_id
    return requested_card_index, canonical_card_id, normalized_items
