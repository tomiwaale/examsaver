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
}


def normalize_action_type(action_type: str) -> str:
    """Canonical content type for an action name (mcq, flashcard, …)."""
    key = (action_type or "").strip().lower()
    return _ACTION_TYPE_ALIASES.get(key, key or "unknown")


def estimate_cost(model: str, tokens: int) -> float:
    """Simple cost estimate — treats all tokens as 'input' for a quick approximation."""
    pricing = COST_PER_1K.get(model, {"input": 0.005, "output": 0})
    return round((tokens / 1000) * pricing["input"], 6)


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
) -> None:
    """
    Insert a record into the ai_logs table using the service role key.

    Fire-and-forget: a logging failure must never break generation. Failures
    are logged at WARNING rather than discarded silently — swallowing them
    without a trace is what hid the dropped-rows bug.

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
            "cost_usd": estimate_cost(model, tokens_used),
            "duration_ms": duration_ms,
            "items_generated": items_generated,
            "error": error,
        }).execute()
    except Exception as exc:
        # Never re-raised — the user's generation already succeeded.
        logger.warning("ai_logs insert failed (%s): %s", action_type, exc)
