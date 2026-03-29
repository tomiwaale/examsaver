"""
Document upload and processing endpoint.
POST /api/v1/documents/upload
"""
from __future__ import annotations

import uuid
from pathlib import Path
from typing import Optional

from fastapi import APIRouter, Depends, File, Form, UploadFile, HTTPException, BackgroundTasks
from fastapi.responses import JSONResponse
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.document_processor.extractor import extract_text
from app.services.document_processor.chunker import chunk_text
from app.services.document_processor.embedder import embed_chunks
from app.services.plan_enforcement import (
    get_plan_limits,
    enforce_file_size,
    enforce_upload_quota,
)

router = APIRouter()


@router.post("/upload")
async def upload_document(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    title: str = Form(...),
    current_user: AuthUser = Depends(get_current_user),
):
    """Upload a document, extract text, and kick off background processing."""

    content = await file.read()
    size_mb = len(content) / (1024 * 1024)

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # ── Plan enforcement ────────────────────────────────────────────────
    limits = await get_plan_limits(current_user.id, sb)
    enforce_file_size(limits, size_mb)
    enforce_upload_quota(limits)
    # ────────────────────────────────────────────────────────────────────

    material_id = str(uuid.uuid4())
    upload_dir = Path(settings.upload_dir) / current_user.id
    upload_dir.mkdir(parents=True, exist_ok=True)
    ext = Path(file.filename or "file").suffix
    file_path = upload_dir / f"{material_id}{ext}"
    file_path.write_bytes(content)

    # Upload to Supabase Storage
    storage_path = f"{current_user.id}/{material_id}{ext}"
    await sb.storage.from_("documents").upload(
        storage_path,
        content,
        {"content-type": file.content_type or "application/octet-stream"},
    )

    # Insert material row
    await sb.table("materials").insert({
        "id": material_id,
        "user_id": current_user.id,
        "title": title,
        "file_name": file.filename,
        "file_path": storage_path,
        "status": "processing",
    }).execute()

    # Increment upload count (fire-and-forget — non-blocking)
    background_tasks.add_task(_increment_upload_count, current_user.id, sb)

    # Process in background
    background_tasks.add_task(
        _process_document,
        file_path=str(file_path),
        material_id=material_id,
        mime_type=file.content_type,
    )

    return JSONResponse({"material_id": material_id, "status": "processing"})


async def _increment_upload_count(user_id: str, sb) -> None:
    try:
        await sb.rpc("increment_upload_count", {"p_user_id": user_id}).execute()
    except Exception:
        pass  # Never block an upload over a counter failure


async def _process_document(file_path: str, material_id: str, mime_type: Optional[str]):
    """Background task: extract text, chunk, embed, store."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    try:
        text = extract_text(file_path, mime_type)

        await sb.table("materials").update({
            "raw_text": text,
            "status": "embedding",
        }).eq("id", material_id).execute()

        chunks = chunk_text(text)
        await embed_chunks(chunks, material_id, sb)

        await sb.table("materials").update({"status": "ready"}).eq(
            "id", material_id
        ).execute()

    except Exception as exc:
        await sb.table("materials").update({
            "status": "error",
            "error_message": str(exc),
        }).eq("id", material_id).execute()
