"""
Utility to log every Gemini API call to the ai_logs table.
Import and call `log_ai_call()` after each generation.
"""

from __future__ import annotations

import time
from typing import Optional
from supabase import create_client
from app.core.config import settings

# Rough cost per 1K tokens (Gemini pricing — update as pricing changes)
COST_PER_1K = {
    "gemini-2.5-flash-lite": {"input": 0.000075, "output": 0.0003},
    "gemini-2.5-flash": {"input": 0.000075, "output": 0.0003},
    "gemini-2.0-flash": {"input": 0.0001, "output": 0.0004},
    "gemini-embedding-001": {"input": 0.0000025, "output": 0},
}


def estimate_cost(model: str, tokens: int) -> float:
    """Simple cost estimate — treats all tokens as 'input' for a quick approximation."""
    pricing = COST_PER_1K.get(model, {"input": 0.005, "output": 0})
    return round((tokens / 1000) * pricing["input"], 6)


def log_ai_call(
    action_type: str,
    model: str,
    tokens_used: int,
    duration_ms: int,
    user_id: Optional[str] = None,
    material_id: Optional[str] = None,
    error: Optional[str] = None,
) -> None:
    """
    Insert a record into the ai_logs table using the service role key.
    This is a fire-and-forget call — errors are swallowed to avoid
    breaking the main generation flow.
    """
    try:
        supabase = create_client(settings.supabase_url, settings.supabase_service_role_key)
        supabase.table("ai_logs").insert({
            "user_id": user_id,
            "material_id": material_id,
            "action_type": action_type,
            "model": model,
            "tokens_used": tokens_used,
            "cost_usd": estimate_cost(model, tokens_used),
            "duration_ms": duration_ms,
            "error": error,
        }).execute()
    except Exception:
        pass  # Never fail the user request due to logging errors
