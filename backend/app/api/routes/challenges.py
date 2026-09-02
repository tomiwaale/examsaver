"""
Challenge endpoints.
POST /api/v1/challenges/generate  — generate questions for a challenge session
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException
from google.genai import errors as genai_errors
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.ai_generator.generator import generate_mcqs_from_topic, generate_mcqs
from app.services.plan_enforcement import can_verify_questions, get_plan_limits

logger = logging.getLogger(__name__)
router = APIRouter()


class GenerateChallengeRequest(BaseModel):
    session_id: str


@router.post("/generate")
async def generate_challenge_questions(
    req: GenerateChallengeRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Load session — challenger must be the caller
    result = await sb.table("challenge_sessions") \
        .select("*") \
        .eq("id", req.session_id) \
        .single() \
        .execute()

    session = result.data
    if not session:
        raise HTTPException(404, "Session not found")
    if session["challenger_id"] != current_user.id:
        raise HTTPException(403, "Only the challenger can generate questions")
    if session["status"] != "pending":
        raise HTTPException(409, f"Session is already {session['status']}")
    existing = await sb.table("challenge_questions") \
        .select("id", count="exact") \
        .eq("session_id", req.session_id) \
        .execute()
    if existing.count and existing.count > 0:
        return {"ok": True, "count": existing.count, "cached": True}

    count = session["question_count"]
    material_id = session.get("material_id")
    topic = session.get("topic")

    # The critic pass is a paid-plan benefit; free users still get questions.
    verify = can_verify_questions(await get_plan_limits(current_user.id, sb))

    # Generate from topic or material
    try:
        if material_id:
            mat = await sb.table("materials") \
                .select("raw_text, status, user_id") \
                .eq("id", material_id) \
                .single() \
                .execute()
            row = mat.data
            if not row:
                raise HTTPException(404, "Material not found")
            if row["user_id"] != current_user.id:
                raise HTTPException(403, "Access denied")
            if row["status"] != "ready":
                raise HTTPException(409, f"Material not ready (status: {row['status']})")
            questions = await generate_mcqs(
                row["raw_text"], count, material_id=material_id,
                user_id=current_user.id, verify=verify,
            )
        elif topic:
            questions = await generate_mcqs_from_topic(
                topic, count, user_id=current_user.id, verify=verify,
            )
        else:
            raise HTTPException(400, "Challenge session is missing a topic or material")
    except HTTPException:
        raise
    except genai_errors.APIError as exc:
        logger.error("Gemini API error generating challenge questions: %s", exc)
        raise HTTPException(502, f"AI generation failed: {exc}")
    except Exception as exc:
        logger.exception("Unexpected error generating challenge questions")
        raise HTTPException(500, f"Question generation failed: {exc}")

    # Store questions
    rows = [
        {
            "session_id": req.session_id,
            "index": i,
            "question": q["question"],
            "options": q["options"],
            "correct_index": q["correct_index"],
            "explanation": q.get("explanation", ""),
            "reference": q.get("reference"),
        }
        for i, q in enumerate(questions)
    ]
    await sb.table("challenge_questions").insert(rows).execute()

    return {"ok": True, "count": len(rows)}
