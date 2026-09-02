"""
Org-scoped document upload and MCQ generation, for competition organizers.

POST /api/v1/org/{org_id}/documents/upload
GET  /api/v1/org/{org_id}/documents/{material_id}
POST /api/v1/org/{org_id}/documents/{material_id}/generate-mcqs

These endpoints exist because the personal /documents and /generate routes
gate on the *uploader's own subscription plan* and fire-and-forget contribute
every generated question into the cross-user shared question_bank — both
wrong for a competition: an org's generation quota shouldn't depend on which
editor happens to click upload, and competition questions must stay secret
until the competition airs rather than being drawable by any student's
personal practice room. So generation here reuses the same extract_text() /
generate_mcqs() building blocks but skips plan enforcement, study_sets, and
the shared bank entirely — nothing persists beyond the materials row itself.
"""
from __future__ import annotations

import logging
import uuid
from pathlib import Path
from typing import Literal, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, File, Form, HTTPException, UploadFile
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.api.routes.documents import _friendly_processing_error
from app.core.config import settings
from app.services.ai_generator.generator import generate_mcqs
from app.services.document_processor.extractor import extract_text

logger = logging.getLogger(__name__)

router = APIRouter()

# Mirrors the viewer < editor < owner order of has_org_role() in
# supabase/migrations/039_organizations.sql — the backend always uses the
# service-role client, so it never benefits from that function's RLS effect
# and must re-check membership explicitly, the same way documents.py/
# generate.py explicitly check material.user_id == current_user.id today.
_ROLE_ORDER = {"viewer": 0, "editor": 1, "owner": 2}

# Independent of any personal plan's mcq_per_doc — orgs aren't metered by the
# editor's subscription tier.
_MAX_GENERATE_COUNT = 60


async def _require_org_role(org_id: str, min_role: str, user_id: str, sb) -> None:
    profile_resp = await sb.table("profiles").select("role").eq("id", user_id).maybe_single().execute()
    if (profile_resp.data or {}).get("role") == "admin":
        return

    member_resp = await sb.table("organization_members") \
        .select("role") \
        .eq("org_id", org_id) \
        .eq("user_id", user_id) \
        .maybe_single() \
        .execute()
    member = member_resp.data
    if not member or _ROLE_ORDER.get(member["role"], -1) < _ROLE_ORDER[min_role]:
        raise HTTPException(
            status_code=403,
            detail="You don't have permission to manage this organization's competitions",
        )


async def _get_org_material(org_id: str, material_id: str, sb) -> dict:
    result = await sb.table("materials") \
        .select("id, org_id, status, raw_text, error_message") \
        .eq("id", material_id) \
        .maybe_single() \
        .execute()
    material = result.data
    if not material or material.get("org_id") != org_id:
        raise HTTPException(status_code=404, detail="Document not found")
    return material


@router.post("/{org_id}/documents/upload")
async def upload_org_document(
    org_id: str,
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    title: str = Form(...),
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    await _require_org_role(org_id, "editor", current_user.id, sb)

    content = await file.read()
    size_mb = len(content) / (1024 * 1024)
    if size_mb > settings.max_upload_size_mb:
        raise HTTPException(
            status_code=413,
            detail=f"File is {size_mb:.1f}MB, which exceeds the {settings.max_upload_size_mb}MB limit.",
        )

    material_id = str(uuid.uuid4())
    ext = Path(file.filename or "file").suffix

    storage_path = f"org/{org_id}/{material_id}{ext}"
    await sb.storage.from_("documents").upload(
        storage_path,
        content,
        {"content-type": file.content_type or "application/octet-stream"},
    )

    upload_dir = Path(settings.upload_dir) / "org" / org_id
    upload_dir.mkdir(parents=True, exist_ok=True)
    file_path = upload_dir / f"{material_id}{ext}"
    file_path.write_bytes(content)

    await sb.table("materials").insert({
        "id": material_id,
        "user_id": current_user.id,
        "org_id": org_id,
        "title": title,
        "file_name": file.filename,
        "file_path": storage_path,
        "status": "processing",
    }).execute()

    background_tasks.add_task(
        _process_org_document,
        file_path=str(file_path),
        material_id=material_id,
        mime_type=file.content_type,
    )

    return {"material_id": material_id, "status": "processing"}


async def _process_org_document(file_path: str, material_id: str, mime_type: Optional[str]) -> None:
    """Extraction only — org documents never need embeddings/chat/search."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    try:
        text = await extract_text(file_path, mime_type)
        if not text.strip():
            raise ValueError(
                "No readable text was found in this file. Try a clearer scan or a text-based PDF."
            )
        await sb.table("materials").update({
            "raw_text": text,
            "status": "ready",
        }).eq("id", material_id).execute()
    except Exception as exc:
        logger.exception("Org document processing failed [material_id=%s]: %s", material_id, exc)
        await sb.table("materials").update({
            "status": "error",
            "error_message": _friendly_processing_error(exc),
        }).eq("id", material_id).execute()
    finally:
        try:
            Path(file_path).unlink(missing_ok=True)
        except Exception:
            pass


@router.get("/{org_id}/documents/{material_id}")
async def get_org_document_status(
    org_id: str,
    material_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    await _require_org_role(org_id, "editor", current_user.id, sb)
    material = await _get_org_material(org_id, material_id, sb)
    return {"status": material["status"], "error_message": material.get("error_message")}


class GenerateMcqsRequest(BaseModel):
    count: int = 10
    difficulty: Literal["basic", "easy", "medium", "hard"] = "basic"


@router.post("/{org_id}/documents/{material_id}/generate-mcqs")
async def generate_org_mcqs(
    org_id: str,
    material_id: str,
    req: GenerateMcqsRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    await _require_org_role(org_id, "editor", current_user.id, sb)
    material = await _get_org_material(org_id, material_id, sb)

    if material["status"] != "ready":
        raise HTTPException(
            status_code=409,
            detail=f"Document is not ready yet (status: {material['status']})",
        )
    if not material.get("raw_text"):
        raise HTTPException(status_code=422, detail="Document has no extractable text. Please re-upload it.")

    count = max(1, min(req.count, _MAX_GENERATE_COUNT))

    # Reused as-is: same prompt, option-shuffling, and Gemini client as
    # personal MCQ generation. Unlike /api/v1/generate/mcqs, the result is
    # returned for review and never written to study_sets or question_bank.
    questions = await generate_mcqs(
        material["raw_text"],
        count,
        material_id=material_id,
        difficulty=req.difficulty,
        user_id=current_user.id,
        # Always reviewed: competition questions are the highest-stakes output
        # in the product, and orgs are paying customers.
        verify=True,
    )
    return {"questions": questions, "count": len(questions)}
