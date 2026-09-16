"""
Utility to log every Gemini API call to the ai_logs table.
Import and call `log_ai_call()` after each generation.
"""

from __future__ import annotations

import logging
from functools import lru_cache
from typing import Optional

from supabase import Client, create_client

from app.core.config import settings

logger = logging.getLogger(__name__)

# Rough cost per 1K tokens (Gemini pricing — update as pricing changes)
COST_PER_1K = {
    "gemini-2.5-flash-lite": {"input": 0.000075, "output": 0.0003},
    "gemini-2.5-flash": {"input": 0.000075, "output": 0.0003},
    "gemini-flash-latest": {"input": 0.000075, "output": 0.0003},
    "gemini-2.0-flash": {"input": 0.0001, "output": 0.0004},
    "gemini-embedding-001": {"input": 0.0000025, "output": 0},
}

# Audio models are billed by wall-clock minute, not by token. Kept in its own
# table rather than faked into COST_PER_1K: generation_stats() (055) sums
# tokens_used, and putting seconds in that column would corrupt every figure on
# the admin dashboard permanently.
COST_PER_MINUTE = {
    "nova-3-medical": 0.0043,
    "nova-3-general": 0.0043,
    "nova-2-medical": 0.0043,
}

# The generator names its calls after the function ("generate_mcqs"), but
# ai_logs reports on content types. Map to a canonical set so the dashboard
# groups cleanly and one content type can't fragment across several names.
#
# NOTE: before migration 055 the ai_logs CHECK constraint rejected every
# unmapped name here, and the insert failure was swallowed below — which is
# why no generation rows exist prior to that migration.
_ACTION_TYPE_ALIASES = {
    "generate_mcqs": "mcq",
    "generate_flashcards": "flashcard",
    "generate_fill_blank": "fill_blank",
    "generate_summary": "summary",
    "challenge_topic_mcq": "mcq",
    "challenge_mcq": "mcq",
    "topic_mcq": "mcq",
    # Metered against the chat quota and conversational in shape, so it
    # groups with chat rather than inflating the summary count.
    "concept_explainer": "chat",
    # All three transcription paths group together. These rows carry minutes in
    # items_generated rather than a question count, and ai_logs_question_types()
    # doesn't include 'transcribe', so they can't inflate the headline figures.
    "transcribe_note": "transcribe",
    # Organising a transcript into notes. Its own type rather than "summary":
    # it is a different job on a different input, and folding it in would make
    # the dashboard's summary count mean two things.
    "format_notes": "notes",
    "transcribe_media": "transcribe",
    "transcribe_youtube": "transcribe",
    # Clinical case scenarios. All five collapse to one row so the dashboard
    # shows "case" rather than five fragments, and "case" is deliberately not a
    # question type, so the headline question/flashcard/summary figures in
    # ai_logs_question_types() are unaffected.
    "case_patient": "case",
    "case_classify": "case",
    "case_consultant": "case",
    "case_judge": "case",
    "case_draft": "case",
}


def normalize_action_type(action_type: str) -> str:
    """Canonical content type for an action name (mcq, flashcard, …)."""
    key = (action_type or "").strip().lower()
    return _ACTION_TYPE_ALIASES.get(key, key or "unknown")


def estimate_cost(model: str, tokens: int) -> float:
    """Simple cost estimate — treats all tokens as 'input' for a quick approximation."""
    pricing = COST_PER_1K.get(model, {"input": 0.005, "output": 0})
    return round((tokens / 1000) * pricing["input"], 6)


def estimate_audio_cost(model: str, seconds: float) -> float:
    """Cost of transcribing `seconds` of audio with a per-minute model."""
    per_minute = COST_PER_MINUTE.get(model, 0.01)
    return round((seconds / 60.0) * per_minute, 6)


@lru_cache(maxsize=1)
def _supabase() -> Client:
    """One reused service-role client — building one per call is wasteful."""
    return create_client(settings.supabase_url, settings.supabase_service_role_key)


def log_ai_call(
    action_type: str,
    model: str,
    tokens_used: int,
    duration_ms: int,
    user_id: Optional[str] = None,
    material_id: Optional[str] = None,
    items_generated: int = 0,
    error: Optional[str] = None,
    cost_usd: Optional[float] = None,
) -> None:
    """
    Insert a record into the ai_logs table using the service role key.

    Fire-and-forget: a logging failure must never break generation. Failures
    are logged at WARNING rather than discarded silently — swallowing them
    without a trace is what hid the dropped-rows bug.

    Pass `cost_usd` for anything not billed by the token — transcription is
    billed by the minute, so the token-based estimate would read zero. Every
    other caller leaves it None and gets the usual estimate.

    This makes a blocking HTTP call; from async code, dispatch it with
    `asyncio.to_thread` so it doesn't stall the event loop.
    """
    try:
        _supabase().table("ai_logs").insert({
            "user_id": user_id,
            "material_id": material_id,
            "action_type": normalize_action_type(action_type),
            "model": model,
            "tokens_used": tokens_used,
            "cost_usd": (
                cost_usd if cost_usd is not None else estimate_cost(model, tokens_used)
            ),
            "duration_ms": duration_ms,
            "items_generated": items_generated,
            "error": error,
        }).execute()
    except Exception as exc:
        # Never re-raised — the user's generation already succeeded.
        logger.warning("ai_logs insert failed (%s): %s", action_type, exc)
