"""Recorded notes: record, transcribe, edit, then turn into study material.

    POST /api/v1/notes/init                 reserve a note, check the minutes
    POST /api/v1/notes/{id}/part            upload one chunk of the audio
    POST /api/v1/notes/{id}/complete        assemble and start transcribing
    POST /api/v1/notes/{id}/rewrite         redo the notes from the transcript
    POST /api/v1/notes/{id}/to-material     feed the transcript to the pipeline
    POST /api/v1/notes/callback             Deepgram's async delivery

Reading, editing and deleting a note are deliberately NOT here: they go
straight through PostgREST under the RLS policies in migration 105, the same
way the app already polls materials.status directly. Only work that needs the
Deepgram key or a quota decision needs a server route.

A recording is whatever the student wanted captured — a lecture, a ward round,
a tutorial — so nothing here is named for one of them.

The upload arrives in parts because a three-hour recording is ~43 MB, well past
what survives one request through Railway's proxy — and because a part that
fails on a weak connection costs one part, not the whole recording.
"""
from __future__ import annotations

import asyncio
import logging
import math
import secrets
import shutil
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    File,
    Form,
    HTTPException,
    Request,
    UploadFile,
)
from fastapi.responses import JSONResponse
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.api.routes.documents import (
    _finish_processing,
    _friendly_processing_error,
    _increment_upload_count,
)
from app.core.config import settings
from app.services.ai_generator.generator import (
    GenerationUnavailableError,
    format_notes,
)
from app.services.ai_logger import estimate_audio_cost, log_ai_call
from app.services.notification_service import notify_material_failed, notify_note_ready
from app.services.plan_enforcement import (
    enforce_note_minutes,
    enforce_upload_quota,
    get_plan_limits,
)
from app.services.sync_mutations import _is_duplicate
from app.services.transcription import TranscriptionResult, active_provider, transcribe

logger = logging.getLogger(__name__)

router = APIRouter()

_MB = 1024 * 1024


# ─────────────────────────────────────────────
# Where the audio lives while we hold it
# ─────────────────────────────────────────────
#
# A flat, obviously-transient directory rather than {upload_dir}/{user_id}/
# like documents use. Nothing here is durable: the audio exists only long
# enough to reach the transcription provider, and a reviewer should be able to
# tell that at a glance. Notably there is no Supabase Storage upload anywhere in
# this file — that is the privacy promise, and it is easier to keep if the
# bytes never have a home to be forgotten in.

def _note_audio_dir(note_id: str) -> Path:
    directory = Path(settings.upload_dir) / "_note_audio" / note_id
    directory.mkdir(parents=True, exist_ok=True)
    return directory


def _discard_audio(note_id: str) -> None:
    """Remove every trace of one note's audio. Safe to call twice."""
    shutil.rmtree(Path(settings.upload_dir) / "_note_audio" / note_id, ignore_errors=True)


def purge_orphan_note_audio(max_age_hours: int = 6) -> int:
    """Delete audio left behind by a process that died mid-transcription.

    FastAPI BackgroundTasks die with the process and Railway redeploys on every
    push, so the `finally` in _transcribe_note is not on its own a guarantee.
    Called at startup; returns how many directories it removed.

    The age is taken from the newest file inside, not from the directory: a
    directory's mtime does not move when an existing part is overwritten, and a
    three-hour recording on a weak connection can legitimately still be
    arriving hours after it started. Deleting a student's parts mid-upload
    would be a worse bug than leaving audio around slightly too long.
    """
    root = Path(settings.upload_dir) / "_note_audio"
    if not root.exists():
        return 0

    cutoff = time.time() - (max_age_hours * 3600)
    removed = 0
    for child in root.iterdir():
        try:
            if not child.is_dir():
                continue
            touched = [f.stat().st_mtime for f in child.iterdir()]
            newest = max(touched) if touched else child.stat().st_mtime
            if newest < cutoff:
                shutil.rmtree(child, ignore_errors=True)
                removed += 1
        except OSError:
            continue

    if removed:
        logger.info("Purged %s orphaned note audio directories", removed)
    return removed


# ─────────────────────────────────────────────
# POST /init
# ─────────────────────────────────────────────

class InitNoteRequest(BaseModel):
    client_note_id: str
    declared_seconds: int
    total_parts: int = 1
    title: str = "Recording"
    recorded_at: Optional[str] = None
    subject_id: Optional[str] = None


@router.post("/init")
async def init_note(
    req: InitNoteRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Reserve a note and charge its declared minutes, before any audio moves.

    The order here IS the idempotency design. The row insert is the first write
    and doubles as the idempotency record: a retry over bad wifi collides on
    (user_id, client_note_id), and we hand back the note we already made rather
    than transcribing and billing the same round twice.
    """
    if req.declared_seconds <= 0:
        raise HTTPException(400, "A recording needs a duration.")

    if req.declared_seconds > settings.note_max_duration_seconds:
        hours = settings.note_max_duration_seconds // 3600
        raise HTTPException(
            413, f"Recordings are limited to {hours} hours. Try splitting this one."
        )

    if req.total_parts < 1:
        raise HTTPException(400, "A recording needs at least one part.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    limits = await get_plan_limits(current_user.id, sb)
    enforce_note_minutes(limits, req.declared_seconds)
    await _enforce_daily_ceiling(sb, current_user.id, req.declared_seconds)

    note_id = str(uuid.uuid4())
    payload = {
        "id": note_id,
        "user_id": current_user.id,
        "client_note_id": req.client_note_id,
        "title": req.title.strip() or "Recording",
        "status": "uploading",
        "declared_seconds": req.declared_seconds,
        "total_parts": req.total_parts,
        "provider": active_provider(),
    }
    if req.recorded_at:
        payload["recorded_at"] = req.recorded_at
    if req.subject_id:
        payload["subject_id"] = req.subject_id

    try:
        await sb.table("notes").insert(payload).execute()
    except Exception as exc:
        if not _is_duplicate(exc):
            raise

        existing = (
            await sb.table("notes")
            .select("id, status, total_parts, parts_received")
            .eq("user_id", current_user.id)
            .eq("client_note_id", req.client_note_id)
            .single()
            .execute()
        )
        row = existing.data or {}
        logger.info(
            "Replayed note init [client_note_id=%s, note_id=%s]",
            req.client_note_id,
            row.get("id"),
        )
        # Nothing charged, nothing queued — the first attempt already did both.
        return JSONResponse({
            "note_id": row.get("id"),
            "status": row.get("status"),
            "total_parts": row.get("total_parts", req.total_parts),
            "parts_received": row.get("parts_received", 0),
            "duplicate": True,
        })

    await sb.rpc("add_note_seconds", {
        "p_user_id": current_user.id,
        "p_seconds": req.declared_seconds,
    }).execute()

    return JSONResponse({
        "note_id": note_id,
        "status": "uploading",
        "total_parts": req.total_parts,
        "parts_received": 0,
        "duplicate": False,
    })


async def _enforce_daily_ceiling(sb, user_id: str, requested_seconds: int) -> None:
    """Bound the rate, not just the month's total.

    A monthly cap says nothing about how fast it can be burned, and a recorder
    left running in a pocket overnight is the cheapest way to turn this feature
    into a bill. Free tiers are already bounded well below this; it exists for
    the paid ones.
    """
    since = (datetime.now(timezone.utc) - timedelta(days=1)).isoformat()
    try:
        result = (
            await sb.table("notes")
            .select("declared_seconds")
            .eq("user_id", user_id)
            .gte("created_at", since)
            .execute()
        )
    except Exception as exc:
        logger.warning("Could not check the daily recording ceiling: %s", exc)
        return

    used = sum(int(r.get("declared_seconds") or 0) for r in (result.data or []))
    if used + requested_seconds > settings.note_max_seconds_per_day:
        hours = settings.note_max_seconds_per_day // 3600
        raise HTTPException(
            429,
            f"That's more than {hours} hours of recording in a day. "
            "Take a break and try again tomorrow.",
        )


# ─────────────────────────────────────────────
# POST /{note_id}/part
# ─────────────────────────────────────────────

@router.post("/{note_id}/part")
async def upload_note_part(
    note_id: str,
    index: int = Form(...),
    file: UploadFile = File(...),
    current_user: AuthUser = Depends(get_current_user),
):
    """Take one chunk of the recording and put it on disk.

    Re-uploading an index overwrites it, so a retry after a dropped connection
    costs nothing and needs no bookkeeping.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    note = await _load_note(sb, note_id, current_user.id)

    if note["status"] not in ("uploading", "error"):
        raise HTTPException(409, "This recording has already been uploaded.")

    if index < 0 or index >= int(note["total_parts"]):
        raise HTTPException(400, "That part number isn't part of this recording.")

    part_path = _note_audio_dir(note_id) / f"{index:04d}.part"

    # Streamed in chunks rather than `await file.read()`: a 5 MB part times a
    # few concurrent uploads is real memory on a small Railway instance, and
    # documents.py only gets away with reading whole files because documents
    # are small.
    max_bytes = settings.note_part_max_mb * _MB
    written = 0
    try:
        with part_path.open("wb") as dst:
            while chunk := await file.read(_MB):
                written += len(chunk)
                if written > max_bytes:
                    raise HTTPException(
                        413, f"Each part must be under {settings.note_part_max_mb} MB."
                    )
                dst.write(chunk)
    except HTTPException:
        part_path.unlink(missing_ok=True)
        raise

    received = len(list(_note_audio_dir(note_id).glob("*.part")))
    await sb.table("notes").update({"parts_received": received}).eq("id", note_id).execute()

    return JSONResponse({"index": index, "parts_received": received, "bytes": written})


# ─────────────────────────────────────────────
# POST /{note_id}/complete
# ─────────────────────────────────────────────

@router.post("/{note_id}/complete")
async def complete_note_upload(
    note_id: str,
    background_tasks: BackgroundTasks,
    current_user: AuthUser = Depends(get_current_user),
):
    """Assemble the parts and start transcribing."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    note = await _load_note(sb, note_id, current_user.id)

    if note["status"] == "transcribing":
        return JSONResponse({"note_id": note_id, "status": "transcribing", "duplicate": True})
    if note["status"] == "ready":
        return JSONResponse({"note_id": note_id, "status": "ready", "duplicate": True})

    declared = int(note["declared_seconds"])

    # Retrying a note that failed: its minutes were refunded when it errored,
    # so they have to be charged again or the second attempt transcribes for
    # free. Re-checking the cap first means a student who has since run out is
    # told so rather than being quietly let through.
    if note["status"] == "error":
        limits = await get_plan_limits(current_user.id, sb)
        enforce_note_minutes(limits, declared)
        await sb.rpc("add_note_seconds", {
            "p_user_id": current_user.id,
            "p_seconds": declared,
        }).execute()

    directory = _note_audio_dir(note_id)
    total_parts = int(note["total_parts"])
    missing = [i for i in range(total_parts) if not (directory / f"{i:04d}.part").exists()]
    if missing:
        # Naming them lets the client re-send only what's absent instead of
        # starting the whole upload again.
        return JSONResponse(
            status_code=409,
            content={"error": "incomplete_upload", "missing_parts": missing},
        )

    assembled = directory / "recording.m4a"
    try:
        await asyncio.to_thread(_concatenate_parts, directory, total_parts, assembled)
    except Exception as exc:
        logger.exception("Could not assemble note audio [note_id=%s]: %s", note_id, exc)
        _discard_audio(note_id)
        await _fail_note(sb, note_id, note, "We couldn't put that recording back together.")
        raise HTTPException(500, "We couldn't put that recording back together.")

    size_mb = assembled.stat().st_size / _MB
    if size_mb > settings.note_max_upload_mb:
        _discard_audio(note_id)
        await _fail_note(sb, note_id, note, "That recording is too large to transcribe.")
        raise HTTPException(413, "That recording is too large to transcribe.")

    await sb.table("notes").update({"status": "transcribing"}).eq("id", note_id).execute()

    try:
        background_tasks.add_task(
            _transcribe_note,
            note_id=note_id,
            user_id=current_user.id,
            audio_path=str(assembled),
            declared_seconds=declared,
            title=note.get("title") or "Recording",
        )
    except Exception:
        # Queueing failed, so nothing will ever clean this up — do it here.
        _discard_audio(note_id)
        raise

    return JSONResponse({"note_id": note_id, "status": "transcribing", "duplicate": False})


def _concatenate_parts(directory: Path, total_parts: int, target: Path) -> None:
    with target.open("wb") as dst:
        for i in range(total_parts):
            with (directory / f"{i:04d}.part").open("rb") as src:
                shutil.copyfileobj(src, dst, length=_MB)


# ─────────────────────────────────────────────
# The background transcription
# ─────────────────────────────────────────────

async def _transcribe_note(
    note_id: str,
    user_id: str,
    audio_path: str,
    declared_seconds: int,
    title: str,
) -> None:
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    started = time.monotonic()

    try:
        result = await transcribe(
            audio_path,
            mime_type="audio/mp4",
            declared_seconds=declared_seconds,
            user_id=user_id,
        )
        if not isinstance(result, TranscriptionResult):
            # Only reachable if a callback_url is ever threaded through here;
            # the async result arrives at /callback instead, so there is
            # nothing to write yet.
            raise RuntimeError("Transcription returned a pending job, not a transcript.")

        await _apply_transcription(
            sb,
            note_id=note_id,
            user_id=user_id,
            result=result,
            declared_seconds=declared_seconds,
            title=title,
            elapsed_ms=int((time.monotonic() - started) * 1000),
        )
    except Exception as exc:
        logger.exception("❌ Note transcription failed [note_id=%s]: %s", note_id, exc)
        # Nothing was transcribed, so nothing is owed.
        await _refund(sb, user_id, declared_seconds)
        await sb.table("notes").update({
            "status": "error",
            "error_message": _friendly_note_error(exc),
        }).eq("id", note_id).execute()
    finally:
        # Unconditional, and before anything else could fail: deleting the
        # audio is not a cleanup step, it's the thing we promised.
        _discard_audio(note_id)


async def _apply_transcription(
    sb,
    *,
    note_id: str,
    user_id: str,
    result: TranscriptionResult,
    declared_seconds: int,
    title: str,
    elapsed_ms: int,
) -> None:
    """Write a finished transcript and settle the ledger.

    Shared by the synchronous path and the async callback, because both have to
    reconcile identically or the two would drift.
    """
    actual = int(round(result.duration_seconds)) or declared_seconds

    # Reconciliation, in whichever direction it runs. The device declares a
    # duration so the quota has a number before anything is spent; the
    # provider's own measurement is what we were actually billed for, so that
    # is what the ledger settles to. Over-charging a student who stopped early
    # is a support ticket; under-charging one whose clock drifted is a rounding
    # error. Symmetry is easier to defend than a one-sided rule.
    delta = actual - declared_seconds
    if delta:
        try:
            await sb.rpc("add_note_seconds", {
                "p_user_id": user_id, "p_seconds": delta,
            }).execute()
        except Exception as exc:
            logger.warning("Could not reconcile note minutes [note_id=%s]: %s", note_id, exc)

    if actual > declared_seconds * 1.5 + 60:
        # Needs a patched client to happen at all, but it's the shape of a
        # deliberate under-declaration to get past the quota check.
        logger.warning(
            "Note duration far exceeded what was declared [note_id=%s, user_id=%s, "
            "declared=%s, actual=%s]",
            note_id, user_id, declared_seconds, actual,
        )

    # Reconciliation lands before the status flips, so a client that sees
    # `ready` can trust duration_seconds.
    await sb.table("notes").update({
        "transcript": result.transcript,
        "duration_seconds": actual,
        "speaker_count": result.speaker_count,
        "provider_model": result.model,
        "provider_request_id": result.request_id,
        "status": "ready",
    }).eq("id", note_id).execute()

    try:
        await asyncio.to_thread(
            log_ai_call,
            action_type="transcribe_note",
            model=result.model,
            tokens_used=0,                 # not a token model — keeps totals honest
            duration_ms=elapsed_ms,
            user_id=user_id,
            material_id=None,
            items_generated=math.ceil(actual / 60),   # minutes billed
            cost_usd=estimate_audio_cost(result.model, actual),
        )
    except Exception as exc:
        logger.warning("Could not log transcription cost [note_id=%s]: %s", note_id, exc)

    try:
        await notify_note_ready(
            supabase_client=sb, user_id=user_id, note_id=note_id, title=title,
        )
    except Exception as exc:
        logger.warning("Could not send note-ready push [note_id=%s]: %s", note_id, exc)

    # Organising the transcript into notes happens *after* the note is already
    # `ready`, deliberately. The transcript is useful on its own, so a model
    # outage here should leave the student with a readable transcript and an
    # empty Notes tab they can retry — not a note stuck in limbo.
    await _write_up_notes(sb, note_id=note_id, user_id=user_id,
                          transcript=result.transcript)


async def _write_up_notes(sb, *, note_id: str, user_id: str, transcript: str) -> None:
    """Rewrite a transcript into structured notes and store them.

    Never raises: every failure path leaves notes_status='error', which the app
    shows as a retry rather than as a broken note.
    """
    started = time.monotonic()
    try:
        notes_md = await format_notes(transcript, user_id=user_id)
    except Exception as exc:
        logger.warning("Could not write up notes [note_id=%s]: %s", note_id, exc)
        try:
            await sb.table("notes").update({
                "notes_status": "error",
            }).eq("id", note_id).execute()
        except Exception:
            pass
        return

    try:
        await sb.table("notes").update({
            "notes_md": notes_md,
            "notes_status": "ready",
            # A rewrite always resets this: what is on screen is the model's
            # again, not something the student typed.
            "notes_edited": False,
        }).eq("id", note_id).execute()
    except Exception as exc:
        logger.warning("Could not store notes [note_id=%s]: %s", note_id, exc)
        return

    logger.info(
        "Wrote up notes [note_id=%s, chars=%s, ms=%s]",
        note_id, len(notes_md), int((time.monotonic() - started) * 1000),
    )


async def _refund(sb, user_id: str, seconds: int) -> None:
    if seconds <= 0:
        return
    try:
        await sb.rpc("add_note_seconds", {
            "p_user_id": user_id, "p_seconds": -seconds,
        }).execute()
    except Exception as exc:
        logger.warning("Could not refund note minutes [user_id=%s]: %s", user_id, exc)


async def _fail_note(sb, note_id: str, note: dict, message: str) -> None:
    await _refund(sb, note["user_id"], int(note.get("declared_seconds") or 0))
    await sb.table("notes").update({
        "status": "error", "error_message": message,
    }).eq("id", note_id).execute()


def _friendly_note_error(exc: Exception) -> str:
    if isinstance(exc, GenerationUnavailableError):
        return (
            "Transcription was busy and couldn't finish. Record again, or try "
            "this one later."
        )
    message = str(exc).strip()
    if isinstance(exc, ValueError) and message:
        return message
    return "We couldn't transcribe that recording. Please try again."


# ─────────────────────────────────────────────
# POST /callback — Deepgram's async delivery
# ─────────────────────────────────────────────

@router.post("/callback")
async def transcription_callback(request: Request, token: str = "", note_id: str = ""):
    """Receive a transcript Deepgram finished on its own time.

    No JWT — Deepgram has none — so a shared secret on the URL is the gate.
    Must be idempotent: Deepgram retries, and a second delivery for a note that
    is already `ready` has to be a no-op rather than a second charge.
    """
    expected = settings.deepgram_callback_token
    if not expected or not secrets.compare_digest(token, expected):
        raise HTTPException(403, "Invalid callback token.")

    if not note_id:
        raise HTTPException(400, "Missing note_id.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    found = await sb.table("notes").select("*").eq("id", note_id).limit(1).execute()
    rows = found.data or []
    if not rows:
        return JSONResponse({"ok": True, "ignored": "unknown note"})

    note = rows[0]
    if note["status"] != "transcribing":
        return JSONResponse({"ok": True, "ignored": f"note is {note['status']}"})

    from app.services.transcription import deepgram as deepgram_service

    try:
        result = deepgram_service.parse_response(await request.json())
    except Exception as exc:
        logger.exception("Bad transcription callback [note_id=%s]: %s", note_id, exc)
        await _refund(sb, note["user_id"], int(note.get("declared_seconds") or 0))
        await sb.table("notes").update({
            "status": "error", "error_message": _friendly_note_error(exc),
        }).eq("id", note_id).execute()
        return JSONResponse({"ok": True})

    await _apply_transcription(
        sb,
        note_id=note_id,
        user_id=note["user_id"],
        result=result,
        declared_seconds=int(note.get("declared_seconds") or 0),
        title=note.get("title") or "Recording",
        elapsed_ms=0,
    )
    _discard_audio(note_id)
    return JSONResponse({"ok": True})


# ─────────────────────────────────────────────
# POST /{note_id}/rewrite
# ─────────────────────────────────────────────

@router.post("/{note_id}/rewrite")
async def rewrite_notes(
    note_id: str,
    background_tasks: BackgroundTasks,
    current_user: AuthUser = Depends(get_current_user),
):
    """Redo the notes from the transcript as it stands now.

    The point of this is the loop it closes: a student fixes a mis-transcribed
    drug name, asks for a rewrite, and the notes are rebuilt from the corrected
    text. Without it the transcript edit would improve nothing they actually
    read.

    Costs one cheap generation call and no recording minutes — the audio is
    long gone by here — so it is not metered, only bounded by the note being
    ready and having a transcript at all.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    note = await _load_note(sb, note_id, current_user.id)

    if note["status"] != "ready" or not (note.get("transcript") or "").strip():
        raise HTTPException(409, "There is no transcript to write up yet.")

    if note.get("notes_status") == "pending":
        return JSONResponse({"note_id": note_id, "notes_status": "pending",
                             "duplicate": True})

    await sb.table("notes").update({
        "notes_status": "pending",
    }).eq("id", note_id).execute()

    background_tasks.add_task(
        _rewrite_notes_task,
        note_id=note_id,
        user_id=current_user.id,
        transcript=note["transcript"],
    )

    return JSONResponse({"note_id": note_id, "notes_status": "pending",
                         "duplicate": False})


async def _rewrite_notes_task(note_id: str, user_id: str, transcript: str) -> None:
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    await _write_up_notes(sb, note_id=note_id, user_id=user_id, transcript=transcript)


# ─────────────────────────────────────────────
# POST /{note_id}/to-material
# ─────────────────────────────────────────────

class ToMaterialRequest(BaseModel):
    title: Optional[str] = None


@router.post("/{note_id}/to-material")
async def note_to_material(
    note_id: str,
    req: ToMaterialRequest,
    background_tasks: BackgroundTasks,
    current_user: AuthUser = Depends(get_current_user),
):
    """Turn a finished transcript into a Material.

    This is the whole payoff: once the material reaches `ready`, MCQs,
    flashcards, fill-in-the-blank, summaries and chat all work on it with no
    new generation code, because it goes through exactly the tail every other
    material does.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    note = await _load_note(sb, note_id, current_user.id)

    if note["status"] != "ready" or not (note.get("transcript") or "").strip():
        raise HTTPException(409, "This recording hasn't finished transcribing yet.")

    # material_id is the idempotency key here, the same way client_note_id is
    # on the upload: a retried conversion returns what it already made.
    if note.get("material_id"):
        existing = (
            await sb.table("materials")
            .select("id, status")
            .eq("id", note["material_id"])
            .limit(1)
            .execute()
        )
        if existing.data:
            return JSONResponse({
                "material_id": existing.data[0]["id"],
                "status": existing.data[0]["status"],
                "duplicate": True,
            })

    limits = await get_plan_limits(current_user.id, sb)
    # Charged as an upload: converting is what consumes the chunk/embed/
    # generate pipeline. A note that is only ever read back cost minutes and
    # should not also cost an upload.
    enforce_upload_quota(limits)

    title = (req.title or note.get("title") or "Recording").strip()
    material_id = str(uuid.uuid4())

    # Questions are generated from the notes when there are notes, and the raw
    # transcript otherwise. The notes are the version the student has read and
    # corrected — generating from an uncorrected transcript instead would throw
    # their edits away at exactly the moment they matter most.
    source_text = (note.get("notes_md") or "").strip() or note["transcript"]

    await sb.table("materials").insert({
        "id": material_id,
        "user_id": current_user.id,
        "title": title,
        "status": "processing",
        "source": "note",
        "subject_id": note.get("subject_id"),
    }).execute()

    await sb.table("notes").update({"material_id": material_id}).eq("id", note_id).execute()

    background_tasks.add_task(_increment_upload_count, current_user.id, sb)
    background_tasks.add_task(
        _process_note_material,
        material_id=material_id,
        text=source_text,
        user_id=current_user.id,
        title=title,
    )

    return JSONResponse({
        "material_id": material_id, "status": "processing", "duplicate": False,
    })


async def _process_note_material(
    material_id: str, text: str, user_id: str, title: str
) -> None:
    """Background task: hand a transcript to the shared processing tail.

    Mirrors _process_url_document — storage_path and file_path stay None
    because, as with a link, nothing was ever stored.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    try:
        await _finish_processing(material_id, text, sb, user_id=user_id, title=title)
    except Exception as exc:
        logger.exception("❌ Note→material failed [material_id=%s]: %s", material_id, exc)
        error_message = _friendly_processing_error(exc)
        await sb.table("materials").update({
            "status": "error",
            "error_message": error_message,
        }).eq("id", material_id).execute()
        try:
            await notify_material_failed(
                supabase_client=sb,
                user_id=user_id,
                material_id=material_id,
                title=title,
                reason=error_message,
            )
        except Exception as notify_exc:
            logger.warning(
                "Could not send material-failed push [material_id=%s]: %s",
                material_id,
                notify_exc,
            )


# ─────────────────────────────────────────────
# Sweeper
# ─────────────────────────────────────────────

async def sweep_stuck_notes(max_age_minutes: int = 30) -> int:
    """Fail notes that never finished, and give their minutes back.

    BackgroundTasks die with the process, so a redeploy mid-transcription
    leaves a note spinning forever with its minutes already charged. Without
    this they accumulate silently.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    cutoff = (datetime.now(timezone.utc) - timedelta(minutes=max_age_minutes)).isoformat()

    try:
        stuck = (
            await sb.table("notes")
            .select("id, user_id, declared_seconds")
            .in_("status", ["uploading", "transcribing"])
            .lt("created_at", cutoff)
            .limit(100)
            .execute()
        )
    except Exception as exc:
        logger.warning("Could not sweep stuck notes: %s", exc)
        return 0

    rows = stuck.data or []
    for row in rows:
        await _refund(sb, row["user_id"], int(row.get("declared_seconds") or 0))
        await sb.table("notes").update({
            "status": "error",
            "error_message": (
                "Transcription didn't finish in time. Your minutes have been "
                "returned — please try again."
            ),
        }).eq("id", row["id"]).execute()
        _discard_audio(row["id"])

    if rows:
        logger.info("Swept %s stuck notes", len(rows))
    return len(rows)


# ─────────────────────────────────────────────
# Shared
# ─────────────────────────────────────────────

async def _load_note(sb, note_id: str, user_id: str) -> dict:
    result = await sb.table("notes").select("*").eq("id", note_id).limit(1).execute()
    rows = result.data or []
    if not rows:
        raise HTTPException(404, "Recording not found.")
    note = rows[0]
    if note["user_id"] != user_id:
        raise HTTPException(403, "That isn't your recording.")
    return note
