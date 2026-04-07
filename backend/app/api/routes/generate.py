"""
Study material generation endpoints.
POST /api/v1/generate/mcqs
POST /api/v1/generate/flashcards
POST /api/v1/generate/fill-blank
POST /api/v1/generate/summary
"""
from __future__ import annotations

from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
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

Difficulty = Literal["basic", "easy", "medium", "hard"]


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
    )

    set_id = await _upsert_study_set(sb, req.material_id, "mcq", questions)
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
        text, count, material_id=req.material_id, difficulty=req.difficulty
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
        text, count, material_id=req.material_id, difficulty=req.difficulty
    )

    set_id = await _upsert_study_set(sb, req.material_id, "fill_blank", questions)
    return {"set_id": set_id, "questions": questions, "count": len(questions)}


@router.post("/summary")
async def create_summary(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    # Summary is always free — no plan enforcement
    text = await _get_material_text(req.material_id, current_user.id)

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    summary = await generate_summary(text, material_id=req.material_id)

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
    import uuid
    existing = await sb.table("study_sets") \
        .select("id") \
        .eq("material_id", material_id) \
        .eq("type", kind) \
        .limit(1) \
        .execute()
    if existing.data:
        set_id = existing.data[0]["id"]
        await sb.table("study_sets").update({"items": items}).eq("id", set_id).execute()
        return set_id
    set_id = str(uuid.uuid4())
    await sb.table("study_sets").insert({
        "id": set_id,
        "material_id": material_id,
        "type": kind,
        "items": items,
    }).execute()
    return set_id
