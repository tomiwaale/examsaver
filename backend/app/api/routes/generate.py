"""
Study material generation endpoints.
POST /api/v1/generate/mcqs
POST /api/v1/generate/flashcards
POST /api/v1/generate/fill-blank
POST /api/v1/generate/summary
"""
from __future__ import annotations

import asyncio
import logging
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services import question_bank
from app.services.ai_generator.generator import (
    generate_fill_blank,
    generate_flashcards,
    generate_mcqs,
    generate_summary,
)
from app.services.plan_enforcement import (
    enforce_difficulty,
    enforce_fill_blank_count,
    enforce_flashcard_count,
    enforce_mcq_count,
    enforce_usmle_mode,
    get_plan_limits,
)

router = APIRouter()
logger = logging.getLogger(__name__)

Difficulty = Literal["basic", "easy", "medium", "hard"]

# Fire-and-forget bank writes; asyncio only weakly references tasks.
_bank_tasks: set[asyncio.Task] = set()


async def _get_material_subject(material_id: str, sb) -> Optional[str]:
    """Subject name for a material, used as a bank retrieval key."""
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


def _bank_questions(
    questions: list,
    *,
    user_id: str,
    material_id: str,
    subject: Optional[str],
    difficulty: str,
) -> None:
    """Store generated MCQs in the shared bank without delaying the response."""
    task = asyncio.create_task(asyncio.to_thread(
        question_bank.ingest_mcqs,
        questions,
        user_id=user_id,
        material_id=material_id,
        subject=subject,
        difficulty=difficulty,
    ))
    _bank_tasks.add(task)
    task.add_done_callback(_bank_tasks.discard)


class GenerateRequest(BaseModel):
    material_id: str
    count: Optional[int] = None
    difficulty: Difficulty = "basic"
    usmle_mode: bool = False          # Premium — clinical case vignette style


async def _get_material_text(material_id: str, user_id: str) -> str:
    """Fetch raw text, verifying the material belongs to the requesting user."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    result = await sb.table("materials") \
        .select("raw_text, status, user_id") \
        .eq("id", material_id) \
        .single() \
        .execute()
    row = result.data
    if not row:
        raise HTTPException(404, "Material not found")
    if row["user_id"] != user_id:
        raise HTTPException(403, "Access denied")
    if row["status"] != "ready":
        raise HTTPException(409, f"Material is not ready yet (status: {row['status']})")
    if not row.get("raw_text"):
        raise HTTPException(422, "Material has no extractable text. Please re-upload the document.")
    return row["raw_text"]


@router.post("/mcqs")
async def create_mcqs(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    limits = await get_plan_limits(current_user.id, sb)

    # Difficulty gating — 'basic' is free, everything else requires Standard+
    if req.difficulty != "basic":
        enforce_difficulty(limits)

    # USMLE mode gating — Premium only
    if req.usmle_mode:
        enforce_usmle_mode(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_mcq_count(limits, req.count or 10)

    questions = await generate_mcqs(
        text,
        count,
        material_id=req.material_id,
        difficulty=req.difficulty,
        usmle_mode=req.usmle_mode,
        user_id=current_user.id,
    )

    set_id = await _insert_quiz_set(
        sb,
        req.material_id,
        "mcq",
        questions,
        difficulty=req.difficulty,
        usmle_mode=req.usmle_mode,
    )

    _bank_questions(
        questions,
        user_id=current_user.id,
        material_id=req.material_id,
        subject=await _get_material_subject(req.material_id, sb),
        difficulty=req.difficulty,
    )

    return {"set_id": set_id, "questions": questions, "count": len(questions)}


@router.post("/flashcards")
async def create_flashcards(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    limits = await get_plan_limits(current_user.id, sb)

    if req.difficulty != "basic":
        enforce_difficulty(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_flashcard_count(limits, req.count or 20)

    cards = await generate_flashcards(
        text, count, material_id=req.material_id, difficulty=req.difficulty,
        user_id=current_user.id,
    )

    set_id = await _upsert_study_set(sb, req.material_id, "flashcard", cards)
    return {"set_id": set_id, "cards": cards, "count": len(cards)}


@router.post("/fill-blank")
async def create_fill_blank(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    limits = await get_plan_limits(current_user.id, sb)

    if req.difficulty != "basic":
        enforce_difficulty(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_fill_blank_count(limits, req.count or 10)

    questions = await generate_fill_blank(
        text, count, material_id=req.material_id, difficulty=req.difficulty,
        user_id=current_user.id,
    )

    set_id = await _insert_quiz_set(
        sb,
        req.material_id,
        "fill_blank",
        questions,
        difficulty=req.difficulty,
    )
    return {"set_id": set_id, "questions": questions, "count": len(questions)}


@router.post("/summary")
async def create_summary(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    # Summary is always free — no plan enforcement
    text = await _get_material_text(req.material_id, current_user.id)

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    summary = await generate_summary(
        text, material_id=req.material_id, user_id=current_user.id
    )

    await sb.table("summaries").upsert({
        "material_id": req.material_id,
        "content": summary,
    }, on_conflict="material_id").execute()
    set_id = await _upsert_study_set(
        sb,
        req.material_id,
        "summary",
        [{"content": summary}],
    )
    return {"set_id": set_id, "summary": summary}


async def _upsert_study_set(sb, material_id: str, kind: str, items: list) -> str:
    """One row per (material, type) — used by flashcards and summaries only.

    Flashcard decks keep a single row because card_reviews (SM-2 state) is
    keyed by study_set_id; a new row per generation would reset every card's
    review schedule. Summaries aren't quizzes, so there is nothing to redo.
    Quizzes go through _insert_quiz_set instead.
    """
    import uuid
    existing = await sb.table("study_sets") \
        .select("id, items") \
        .eq("material_id", material_id) \
        .eq("type", kind) \
        .order("created_at", desc=True) \
        .limit(1) \
        .execute()
    if existing.data:
        set_id = existing.data[0]["id"]
        if kind == "flashcard":
            items = _carry_over_card_ids(existing.data[0].get("items"), items)
        await sb.table("study_sets").update({
            "items": items,
            "question_count": len(items),
            "updated_at": _now_iso(),
        }).eq("id", set_id).execute()
        if kind == "flashcard":
            await _drop_stranded_card_reviews(sb, set_id, items)
        return set_id
    set_id = str(uuid.uuid4())
    await sb.table("study_sets").insert({
        "id": set_id,
        "material_id": material_id,
        "type": kind,
        "items": items,
        "question_count": len(items),
    }).execute()
    return set_id


def _card_key(card: Any) -> str:
    """Identity of a flashcard across regenerations: its prompt."""
    if not isinstance(card, dict):
        return ""
    return " ".join(str(card.get("front") or "").split()).casefold()


def _carry_over_card_ids(old_items: Any, new_items: list) -> list:
    """Give regenerated cards the ids their earlier versions had.

    Overwriting a deck in place keeps card_reviews attached to the set, but the
    generator mints a fresh uuid per card, so without this every card's SM-2
    schedule is stranded on an id that no longer exists — and those rows stay
    due forever, inflating the home queue with cards no session can show.
    """
    if not isinstance(old_items, list):
        return new_items

    ids_by_key: dict[str, str] = {}
    for old in old_items:
        key = _card_key(old)
        card_id = old.get("id") if isinstance(old, dict) else None
        if key and card_id:
            ids_by_key.setdefault(key, str(card_id))

    carried: list = []
    used: set[str] = set()
    for card in new_items:
        if not isinstance(card, dict):
            carried.append(card)
            continue
        previous_id = ids_by_key.get(_card_key(card))
        if previous_id and previous_id not in used:
            used.add(previous_id)
            carried.append({**card, "id": previous_id})
        else:
            carried.append(card)
    return carried


async def _drop_stranded_card_reviews(sb, set_id: str, items: list) -> None:
    """Delete SM-2 rows for cards this deck no longer contains.

    They can never be reviewed again, so they would otherwise sit permanently
    past due in every due-card count.
    """
    live_ids = [
        str(card["id"])
        for card in items
        if isinstance(card, dict) and card.get("id")
    ]
    if not live_ids:
        return
    await sb.table("card_reviews").delete().eq("study_set_id", set_id).not_.in_(
        "card_id", live_ids
    ).execute()


async def _insert_quiz_set(
    sb,
    material_id: str,
    kind: str,
    items: list,
    *,
    difficulty: str,
    usmle_mode: bool = False,
) -> str:
    """Save a generated quiz as a NEW row so the user keeps every version.

    Each mcq / fill_blank generation becomes its own saved quiz the user can
    find in their library and redo later — regenerating never overwrites an
    earlier quiz.
    """
    import uuid
    material_title = await _get_material_title(material_id, sb)
    set_id = str(uuid.uuid4())
    await sb.table("study_sets").insert({
        "id": set_id,
        "material_id": material_id,
        "type": kind,
        "items": items,
        "title": _default_quiz_title(
            material_title,
            kind,
            len(items),
            difficulty=difficulty,
            usmle_mode=usmle_mode,
        ),
        "difficulty": difficulty,
        "usmle_mode": usmle_mode,
        "question_count": len(items),
    }).execute()
    return set_id


def _default_quiz_title(
    material_title: str,
    kind: str,
    count: int,
    *,
    difficulty: str,
    usmle_mode: bool,
) -> str:
    """e.g. "Pharmacology — Hard · 20 questions". Users can rename it later."""
    base = (material_title or "").strip() or "Untitled"
    parts = [difficulty.capitalize() if difficulty else "Basic"]
    if usmle_mode:
        parts.append("USMLE")
    parts.append(f"{count} {'question' if count == 1 else 'questions'}")
    if kind == "fill_blank":
        parts.append("fill-in-the-blank")
    return f"{base} — {' · '.join(parts)}"


async def _get_material_title(material_id: str, sb) -> str:
    try:
        result = await sb.table("materials") \
            .select("title") \
            .eq("id", material_id) \
            .single() \
            .execute()
        return (result.data or {}).get("title") or ""
    except Exception:
        return ""


def _now_iso() -> str:
    from datetime import datetime, timezone
    return datetime.now(timezone.utc).isoformat()
