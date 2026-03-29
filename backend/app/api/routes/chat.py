"""
Document chat endpoint — RAG-powered Q&A with plan enforcement.
POST /api/v1/chat/{material_id}
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.chat_engine.rag_chat import chat_with_document
from app.services.plan_enforcement import enforce_chat_quota, get_plan_limits

router = APIRouter()


class ChatMessage(BaseModel):
    role: str  # "user" | "assistant"
    content: str


class ChatRequest(BaseModel):
    question: str
    history: list[ChatMessage] = []


@router.post("/{material_id}")
async def chat(
    material_id: str,
    req: ChatRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(
        settings.supabase_url, settings.supabase_service_role_key
    )

    # ── Verify material exists, is ready, and belongs to this user ────────────
    result = await sb.table("materials") \
        .select("status, user_id") \
        .eq("id", material_id) \
        .single() \
        .execute()
    if not result.data:
        raise HTTPException(404, "Material not found")
    if result.data["user_id"] != current_user.id:
        raise HTTPException(403, "Access denied")
    if result.data["status"] != "ready":
        raise HTTPException(409, "Material is not ready for chat yet")

    # ── Plan enforcement ──────────────────────────────────────────────────────
    limits = await get_plan_limits(current_user.id, sb)
    enforce_chat_quota(limits)

    # ── Generate answer ───────────────────────────────────────────────────────
    answer = await chat_with_document(
        question=req.question,
        material_id=material_id,
        chat_history=[m.model_dump() for m in req.history],
        supabase=sb,
    )

    # ── Persist chat turn ─────────────────────────────────────────────────────
    await sb.table("chat_history").insert([
        {"material_id": material_id, "role": "user",      "content": req.question},
        {"material_id": material_id, "role": "assistant", "content": answer},
    ]).execute()

    # ── Increment usage counter (via atomic DB function) ──────────────────────
    usage_res = await sb.rpc(
        "increment_chat_count", {"p_user_id": current_user.id}
    ).execute()
    new_count = usage_res.data if isinstance(usage_res.data, int) else None

    # Compute remaining for the client to display
    cap = limits.chat_messages_per_day
    remaining = None if cap == -1 else max(0, cap - (new_count or limits.chat_used + 1))

    return {"answer": answer, "remaining": remaining, "cap": cap if cap != -1 else None}
