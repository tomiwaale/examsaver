"""Admin-only AI campaign copywriter.

The model writes structured copy, never HTML. The dashboard places that copy
inside its tested, responsive ExamSaver email shell, so a creative request
cannot produce a broken layout or introduce unsafe markup.
"""
from __future__ import annotations

import json
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field, field_validator

from app.api.dependencies import AuthUser, get_current_user
from app.core.supabase_client import get_supabase
from app.services.ai_generator.generator import _chat

router = APIRouter()


class CampaignDraftRequest(BaseModel):
    brief: Annotated[str, Field(min_length=12, max_length=4000)]
    audience: Annotated[str, Field(max_length=1000)] = ""

    @field_validator("brief", "audience")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return " ".join(value.strip().split())


class CampaignDraft(BaseModel):
    subject: Annotated[str, Field(min_length=3, max_length=150)]
    from_name: Annotated[str, Field(min_length=2, max_length=60)]
    preheader: Annotated[str, Field(min_length=10, max_length=180)]
    eyebrow: Annotated[str, Field(min_length=2, max_length=45)]
    headline: Annotated[str, Field(min_length=5, max_length=90)]
    intro: Annotated[str, Field(min_length=30, max_length=420)]
    highlight: Annotated[str, Field(min_length=15, max_length=220)]
    steps: list[Annotated[str, Field(min_length=8, max_length=170)]]
    cta: Annotated[str, Field(min_length=3, max_length=40)]
    closing: Annotated[str, Field(min_length=20, max_length=300)]

    @field_validator("subject", "from_name", "preheader", "eyebrow", "headline", "intro", "highlight", "cta", "closing")
    @classmethod
    def no_newlines(cls, value: str) -> str:
        return " ".join(value.replace("\r", " ").replace("\n", " ").split())

    @field_validator("steps")
    @classmethod
    def three_clean_steps(cls, value: list[str]) -> list[str]:
        if len(value) != 3:
            raise ValueError("Exactly three steps are required")
        return [" ".join(item.replace("\r", " ").replace("\n", " ").split()) for item in value]


async def require_admin(current_user: AuthUser) -> None:
    supabase = await get_supabase()
    result = await supabase.table("profiles") \
        .select("role, is_banned") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = result.data or {}
    if profile.get("is_banned") or profile.get("role") != "admin":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin access required")


@router.post("/email-campaign-draft", response_model=CampaignDraft)
async def create_email_campaign_draft(
    request: CampaignDraftRequest,
    current_user: AuthUser = Depends(get_current_user),
) -> CampaignDraft:
    await require_admin(current_user)

    prompt = f'''You are the campaign copywriter for ExamSaver, a study app for students.
Write a warm, specific, credible email campaign from the admin's brief. Do not guilt or shame
learners. Do not invent discounts, deadlines, features, outcomes, links, or statistics.

The dashboard will put your copy inside a fixed branded template with one button that opens
ExamSaver. Write copy only for the JSON fields below: no HTML, Markdown, or extra keys.
Use exactly three short, practical steps. The sender is a human from ExamSaver.

Admin brief: {request.brief}
Audience context: {request.audience or "Not specified"}

Return valid JSON with exactly this shape:
{{
  "subject": "...",
  "from_name": "Tomi from ExamSaver",
  "preheader": "...",
  "eyebrow": "...",
  "headline": "...",
  "intro": "...",
  "highlight": "...",
  "steps": ["...", "...", "..."],
  "cta": "...",
  "closing": "..."
}}'''

    try:
        raw, _ = await _chat(
            prompt,
            "email_campaign_draft",
            json_output=True,
            temperature=0.7,
            user_id=current_user.id,
            max_output_tokens=1200,
        )
        return CampaignDraft.model_validate(json.loads(raw))
    except HTTPException:
        raise
    except Exception as exc:
        # Do not leak provider responses or prompt fragments to the dashboard.
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Could not create an email draft. Please try again.",
        ) from exc
