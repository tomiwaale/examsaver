"""
Shared question bank.

Every MCQ the generator produces is retained in a cross-user pool
(`question_bank`). Quizzes can then be served from storage instead of the
model, which cuts Gemini quota use and removes 503 exposure from the room
path entirely.

Two entry points:
  * `ingest_mcqs`  — store newly generated questions (fire-and-forget)
  * `draw_mcqs`    — pull questions back out, newest-unserved first

Both are best-effort: a bank failure must never break generation, so every
public function swallows its own errors and logs them.
"""
from __future__ import annotations

import hashlib
import logging
import re
from typing import Any, Optional

from app.core.config import settings
from app.services.ai_generator.generator import _shuffle_mcq_options

logger = logging.getLogger(__name__)

# Fields carried into the bank. `reference` is deliberately excluded — it holds
# a verbatim quote from the uploader's source document, which is meaningful
# only while studying your own material and should not be pooled across users.
_BANK_FIELDS = ("question", "options", "correct_index", "explanation")


def _client():
    """Service-role client. Imported lazily so tests can stub this module.

    Shared process-wide rather than built per call: `ingest_mcqs` runs in a
    worker thread on every generation and reaches for a client twice, so a
    fresh one here meant two more unclosed connection pools per quiz.
    """
    from app.core.supabase_client import get_supabase_sync

    return get_supabase_sync()


def normalize_question(text: Any) -> str:
    """Lowercase, strip punctuation and collapse whitespace — the dedupe basis."""
    return re.sub(r"[^a-z0-9]+", " ", str(text or "").lower()).strip()


def question_hash(question: Any) -> str:
    """Stable dedupe key. Matches the generator's own normalisation rules."""
    return hashlib.sha256(normalize_question(question).encode("utf-8")).hexdigest()


def _valid(item: dict[str, Any]) -> bool:
    """Reject anything that would produce an unplayable question."""
    question = str(item.get("question") or "").strip()
    options = item.get("options")
    index = item.get("correct_index")
    return (
        bool(question)
        and isinstance(options, list)
        and len(options) >= 2
        and isinstance(index, int)
        and 0 <= index < len(options)
    )


def _to_row(
    item: dict[str, Any],
    *,
    user_id: Optional[str],
    material_id: Optional[str],
    subject: Optional[str],
    difficulty: str,
) -> dict[str, Any]:
    row = {key: item.get(key) for key in _BANK_FIELDS}
    row.update({
        "question_hash": question_hash(item.get("question")),
        "topic": (str(item.get("topic")).strip() or None) if item.get("topic") else None,
        "subject": subject.strip().lower() if subject else None,
        "difficulty": difficulty,
        "source_user_id": user_id,
        "source_material_id": material_id,
    })
    return row


def ingest_mcqs(
    questions: list[dict[str, Any]],
    *,
    user_id: Optional[str] = None,
    material_id: Optional[str] = None,
    subject: Optional[str] = None,
    difficulty: str = "basic",
) -> int:
    """
    Store questions in the bank, skipping duplicates and invalid items.

    Returns the number of rows sent. Blocking — call via `asyncio.to_thread`
    from async code. Never raises.
    """
    try:
        if not questions:
            return 0

        if user_id and _has_opted_out(user_id):
            logger.debug("Skipping bank ingest — user %s opted out", user_id)
            return 0

        rows: list[dict[str, Any]] = []
        seen: set[str] = set()
        for item in questions:
            if not isinstance(item, dict) or not _valid(item):
                continue
            row = _to_row(
                item,
                user_id=user_id,
                material_id=material_id,
                subject=subject,
                difficulty=difficulty,
            )
            # De-dupe within this batch too — upsert rejects repeated keys in
            # a single payload.
            if row["question_hash"] in seen:
                continue
            seen.add(row["question_hash"])
            rows.append(row)

        if not rows:
            return 0

        # ignore_duplicates keeps the original contributor's row when the same
        # question has already been banked by someone else.
        _client().table("question_bank").upsert(
            rows, on_conflict="question_hash", ignore_duplicates=True
        ).execute()
        return len(rows)

    except Exception as exc:
        logger.warning("Question bank ingest failed: %s", exc)
        return 0


def draw_mcqs(
    count: int,
    *,
    topic: Optional[str] = None,
    subject: Optional[str] = None,
    difficulty: Optional[str] = None,
    exclude_user_id: Optional[str] = None,
    material_id: Optional[str] = None,
) -> list[dict[str, Any]]:
    """
    Pull up to `count` questions from the bank.

    `material_id`, when given, scopes the draw to that exact source document —
    no subject/topic fallback and no `exclude_user_id`, so a material-backed
    room can never be filled with another material's (or another user's)
    questions. Without it, `topic`/`subject` do broad, pooled matching across
    users and `exclude_user_id` drops that user's own contributions — the
    correct behaviour only for topic-only rooms with no source document.

    Returns [] when the bank cannot satisfy the request — callers fall back
    to generation. Never raises.
    """
    try:
        result = _client().rpc(
            "draw_bank_questions",
            {
                "p_count": count,
                "p_topic": topic,
                "p_subject": subject,
                "p_difficulty": difficulty,
                "p_exclude_user": exclude_user_id,
                "p_material_id": material_id,
            },
        ).execute()

        rows = result.data or []
        # Re-shuffle option order on every draw: rows banked before the
        # generator started shuffling carry a heavy correct-answer-is-A bias,
        # and re-rolling positions per draw also stops repeat players from
        # remembering answers by position.
        return _shuffle_mcq_options([
            {
                "question": row["question"],
                "options": row["options"],
                "correct_index": row["correct_index"],
                "explanation": row.get("explanation") or "",
                "topic": row.get("topic"),
            }
            for row in rows
            if _valid(row)
        ])

    except Exception as exc:
        logger.warning("Question bank draw failed: %s", exc)
        return []


def _has_opted_out(user_id: str) -> bool:
    """True when the contributor has opted out of the shared bank."""
    try:
        result = (
            _client()
            .table("profiles")
            .select("question_bank_opt_out")
            .eq("id", user_id)
            .single()
            .execute()
        )
        return bool((result.data or {}).get("question_bank_opt_out"))
    except Exception as exc:
        # Fail closed: if we can't confirm consent, don't bank the questions.
        logger.warning("Opt-out check failed for %s — skipping ingest: %s", user_id, exc)
        return True
