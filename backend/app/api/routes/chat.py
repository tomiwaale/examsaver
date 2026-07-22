"""
Document chat endpoint — RAG-powered Q&A with plan enforcement.
POST /api/v1/chat/{material_id}  — ask a question, persists the turn
GET  /api/v1/chat/{material_id}  — fetch the saved conversation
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

_HISTORY_LIMIT = 300  # most recent messages returned to the client


class ChatMessage(BaseModel):
    role: str  # "user" | "assistant"
    content: str


class ChatRequest(BaseModel):
    question: str
    history: list[ChatMessage] = []


async def _verify_material_access(material_id: str, user_id: str, sb) -> dict:
    result = await sb.table("materials") \
        .select("status, user_id") \
        .eq("id", material_id) \
        .single() \
        .execute()
    if not result.data:
        raise HTTPException(404, "Material not found")
    if result.data["user_id"] != user_id:
        raise HTTPException(403, "Access denied")
    return result.data


@router.get("/{material_id}")
async def get_chat_history(
    material_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(
        settings.supabase_url, settings.supabase_service_role_key
    )
    await _verify_material_access(material_id, current_user.id, sb)

    # Ordered by id (not created_at) — both turns of an exchange are inserted
    # in a single statement and can share the same timestamp.
    result = await sb.table("chat_history") \
        .select("role, content, created_at") \
        .eq("material_id", material_id) \
        .order("id", desc=True) \
        .limit(_HISTORY_LIMIT) \
        .execute()

    messages = list(reversed(result.data or []))
    return {"messages": messages}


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
    material = await _verify_material_access(material_id, current_user.id, sb)
    if material["status"] != "ready":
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
