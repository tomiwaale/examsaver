"""
Document chat endpoint — RAG-powered Q&A with plan enforcement.
POST /api/v1/chat/{material_id}  — ask a question, persists the turn
GET  /api/v1/chat/{material_id}  — fetch the saved conversation
"""
from __future__ import annotations

import json
import logging

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import StreamingResponse
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.ai_generator.generator import GenerationUnavailableError
from app.services.chat_engine.rag_chat import chat_with_document_stream
from app.services.plan_enforcement import enforce_chat_quota, get_plan_limits

logger = logging.getLogger(__name__)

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
    """Stream the answer back as Server-Sent Events instead of waiting for
    the full generation. Each event is `data: {...}\\n\\n` with one of:
      {"delta": "..."}                              — a text chunk
      {"done": true, "remaining": n, "cap": n}       — stream finished, quota
      {"error": "..."}                               — generation failed

    Everything that can fail before any content is sent (auth, ownership,
    quota) still raises a normal HTTPException with its usual status code —
    only the actual generation happens inside the stream.
    """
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

    history = [m.model_dump() for m in req.history]

    async def event_stream():
        answer_parts: list[str] = []
        try:
            async for delta in chat_with_document_stream(
                question=req.question,
                material_id=material_id,
                chat_history=history,
                supabase=sb,
            ):
                answer_parts.append(delta)
                yield f"data: {json.dumps({'delta': delta})}\n\n"
        except Exception as exc:
            message = (
                str(exc) if isinstance(exc, GenerationUnavailableError)
                else "Something went wrong generating a response. Please try again."
            )
            logger.exception("Chat stream failed [material_id=%s]: %s", material_id, exc)
            yield f"data: {json.dumps({'error': message})}\n\n"
            return

        answer = "".join(answer_parts) or "Sorry, I couldn't generate a response."

        # ── Persist chat turn ───────────────────────────────────────────────
        await sb.table("chat_history").insert([
            {"material_id": material_id, "role": "user",      "content": req.question},
            {"material_id": material_id, "role": "assistant", "content": answer},
        ]).execute()

        # ── Increment usage counter (via atomic DB function) ────────────────
        usage_res = await sb.rpc(
            "increment_chat_count", {"p_user_id": current_user.id}
        ).execute()
        new_count = usage_res.data if isinstance(usage_res.data, int) else None

        cap = limits.chat_messages_per_day
        remaining = None if cap == -1 else max(0, cap - (new_count or limits.chat_used + 1))

        yield f"data: {json.dumps({'done': True, 'remaining': remaining, 'cap': cap if cap != -1 else None})}\n\n"

    return StreamingResponse(event_stream(), media_type="text/event-stream")
