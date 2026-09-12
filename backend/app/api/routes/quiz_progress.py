"""
MCQ / fill-blank progress endpoint.
POST /api/v1/quiz/results

Records per-question correct/incorrect results at the end of an MCQ or
fill-blank session and schedules each question for spaced re-review using
the same SM-2 algorithm flashcards use (app.services.spaced_repetition).

This replaces the client's old direct call to the `record_quiz_results`
Postgres RPC (which only tracked a one-way mastery latch, no forgetting
curve). The mastery latch semantics are preserved here byte-for-byte —
correct answers still need a 2-in-a-row streak to flip `is_mastered`, and
once true it never reverts — this just also computes a real next_review_at
alongside it.
"""
from __future__ import annotations

import logging
from datetime import datetime
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.spaced_repetition import compute_sm2
from app.services.sync_mutations import claim_mutation
from app.api.routes.flashcards import resolve_reviewed_at

router = APIRouter()
logger = logging.getLogger(__name__)


class QuizQuestionResult(BaseModel):
    question_index: int = Field(ge=0)
    is_correct: bool


class QuizResultsRequest(BaseModel):
    study_set_id: str
    results: list[QuizQuestionResult]
    # Wall-clock length of the run, used for the attempt history timeline.
    duration_seconds: int | None = Field(default=None, ge=0)
    # When the quiz was taken. Sent by the offline queue so the questions are
    # scheduled from then rather than from when the run synced; clamped by
    # resolve_reviewed_at(), which does not trust the device clock.
    answered_at: datetime | None = None
    # Idempotency key for the same queue — without it a replayed run would be
    # appended to the attempt history a second time.
    client_mutation_id: str | None = None


@router.post("/results")
async def record_quiz_results(
    req: QuizResultsRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    await _verify_owned_quiz_set(sb, req.study_set_id, current_user.id)

    if not req.results:
        return {"ok": True, "updated": 0}

    # Claim before any write. A replay that loses this race already recorded its
    # attempt, and repeating it would show the user a quiz they took once twice
    # in their history.
    first_time = await claim_mutation(
        sb,
        user_id=current_user.id,
        client_mutation_id=req.client_mutation_id,
        kind="quiz_results",
    )
    if not first_time:
        return {"ok": True, "updated": 0, "duplicate": True}

    answered_at = resolve_reviewed_at(req.answered_at)

    existing_resp = await sb.table("question_mastery").select(
        "question_index, consecutive_correct, is_mastered, ease_factor, interval_days"
    ).eq("user_id", current_user.id).eq("study_set_id", req.study_set_id).execute()

    prior_by_index: dict[int, dict[str, Any]] = {
        row["question_index"]: row for row in (existing_resp.data or [])
    }

    rows: list[dict[str, Any]] = []
    for result in req.results:
        prior = prior_by_index.get(result.question_index, {})

        next_state = compute_sm2(
            rating="good" if result.is_correct else "again",
            prev_repetitions=int(prior.get("consecutive_correct") or 0),
            prev_ease_factor=float(prior.get("ease_factor") or 2.5),
            prev_interval_days=int(prior.get("interval_days") or 0),
            now=answered_at,
        )

        rows.append({
            "user_id": current_user.id,
            "study_set_id": req.study_set_id,
            "question_index": result.question_index,
            # next_state.repetitions is the same "consecutive correct, reset
            # on any miss" counter the old mastery-only RPC tracked — SM-2's
            # repetitions and the mastery streak are the same number.
            "consecutive_correct": next_state.repetitions,
            "is_mastered": bool(prior.get("is_mastered")) or next_state.repetitions >= 2,
            "ease_factor": next_state.ease_factor,
            "interval_days": next_state.interval_days,
            "next_review_at": next_state.next_review_at.isoformat(),
            "last_answered_at": next_state.reviewed_at.isoformat(),
            "updated_at": next_state.reviewed_at.isoformat(),
        })

    await sb.table("question_mastery").upsert(
        rows, on_conflict="user_id,study_set_id,question_index"
    ).execute()

    attempt = await _record_attempt(sb, req, current_user.id)

    return {"ok": True, "updated": len(rows), "attempt": attempt}


async def _record_attempt(
    sb, req: QuizResultsRequest, user_id: str
) -> dict[str, Any] | None:
    """Append this run to the quiz's attempt history.

    Best-effort: a failure here must not lose the mastery/SM-2 update the
    caller already committed, so the session still reports success.
    """
    correct_count = sum(1 for r in req.results if r.is_correct)
    try:
        result = await sb.rpc("record_quiz_attempt", {
            "p_user_id": user_id,
            "p_study_set_id": req.study_set_id,
            "p_total_questions": len(req.results),
            "p_correct_count": correct_count,
            "p_duration_seconds": req.duration_seconds,
            "p_answers": [
                {"question_index": r.question_index, "is_correct": r.is_correct}
                for r in req.results
            ],
        }).execute()
        return getattr(result, "data", None)
    except Exception:
        logger.exception(
            "Failed to record quiz attempt for study_set_id=%s", req.study_set_id
        )
        return None


async def _verify_owned_quiz_set(sb, study_set_id: str, user_id: str) -> None:
    study_set_resp = await sb.table("study_sets").select(
        "id, material_id, type"
    ).eq("id", study_set_id).maybe_single().execute()
    study_set = getattr(study_set_resp, "data", None)
    if not study_set:
        raise HTTPException(404, "Study set not found")
    if study_set["type"] not in ("mcq", "fill_blank"):
        raise HTTPException(400, "Study set is not an MCQ or fill-blank set")

    material_resp = await sb.table("materials").select("user_id").eq(
        "id", study_set["material_id"]
    ).maybe_single().execute()
    material = getattr(material_resp, "data", None)
    if not material or material["user_id"] != user_id:
        raise HTTPException(403, "Access denied")
