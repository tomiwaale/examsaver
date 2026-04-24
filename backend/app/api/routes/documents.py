"""
Document upload, processing, and deletion endpoints.
POST /api/v1/documents/upload
DELETE /api/v1/documents/{material_id}
"""
from __future__ import annotations

import logging
import uuid
from pathlib import Path
from typing import Optional

logger = logging.getLogger(__name__)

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
        storage_path=storage_path,
        material_id=material_id,
        mime_type=file.content_type,
        user_id=current_user.id,
        title=title,
    )

    return JSONResponse({"material_id": material_id, "status": "processing"})


@router.delete("/{material_id}")
async def delete_document(
    material_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Delete a user's uploaded material and clean up stored files."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    material_resp = await sb.table("materials") \
        .select("id, user_id, file_path") \
        .eq("id", material_id) \
        .maybe_single() \
        .execute()
    material = material_resp.data

    if not material:
        raise HTTPException(status_code=404, detail="Material not found")
    if material["user_id"] != current_user.id:
        raise HTTPException(status_code=403, detail="Access denied")

    await sb.table("materials").delete().eq("id", material_id).execute()

    storage_path = material.get("file_path")
    if storage_path:
        try:
            await sb.storage.from_("documents").remove([storage_path])
        except Exception:
            pass

        local_path = Path(settings.upload_dir) / storage_path
        try:
            local_path.unlink(missing_ok=True)
        except Exception:
            pass

    return {"status": "deleted", "material_id": material_id}


async def _increment_upload_count(user_id: str, sb) -> None:
    try:
        await sb.rpc("increment_upload_count", {"p_user_id": user_id}).execute()
    except Exception:
        pass  # Never block an upload over a counter failure


async def _process_document(
    file_path: str,
    storage_path: str,
    material_id: str,
    mime_type: Optional[str],
    user_id: str = "",
    title: str = "",
):
    """Background task: extract text, chunk, embed, store."""
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    try:
        logger.info(
            "Started document processing [material_id=%s, mime_type=%s, file_path=%s]",
            material_id,
            mime_type,
            file_path,
        )
        text = extract_text(file_path, mime_type)
        logger.info(
            "Finished text extraction [material_id=%s, characters=%s]",
            material_id,
            len(text),
        )
        if not text.strip():
            raise ValueError(
                "No readable text was found in this file. Try a clearer scan or a text-based PDF."
            )

        await sb.table("materials").update({
            "raw_text": text,
            "status": "embedding",
        }).eq("id", material_id).execute()

        chunks = chunk_text(text)
        if not chunks:
            raise ValueError(
                "We extracted text from this file, but there was not enough usable content to process."
            )
        embedding_warning: Optional[str] = None
        try:
            await embed_chunks(chunks, material_id, sb)
        except Exception as exc:
            if settings.graceful_no_embedding_mode and _is_embedding_quota_error(exc):
                logger.warning(
                    "⚠️ Embedding quota exhausted [material_id=%s]. Marking material ready without embeddings.",
                    material_id,
                )
                embedding_warning = (
                    "Document text was processed, but semantic search/chat context is limited right now "
                    "because embedding quota is exhausted."
                )
            else:
                raise

        update_payload = {"status": "ready"}
        if embedding_warning:
            update_payload["error_message"] = embedding_warning
        await sb.table("materials").update(update_payload).eq("id", material_id).execute()
        logger.info("Document processing complete [material_id=%s]", material_id)

        if settings.delete_original_after_processing and storage_path:
            removed_from_storage = False
            try:
                await sb.storage.from_("documents").remove([storage_path])
                removed_from_storage = True
            except Exception as exc:
                logger.warning(
                    "⚠️ Failed to delete original storage file [material_id=%s, path=%s]: %s",
                    material_id,
                    storage_path,
                    exc,
                )

            if removed_from_storage:
                await sb.table("materials").update({"file_path": None}).eq(
                    "id", material_id
                ).execute()

            try:
                Path(file_path).unlink(missing_ok=True)
            except Exception as exc:
                logger.warning(
                    "⚠️ Failed to delete local temp file [material_id=%s, path=%s]: %s",
                    material_id,
                    file_path,
                    exc,
                )

        if user_id:
            await sb.rpc("log_activity", {
                "p_user_id": user_id,
                "p_type": "material_uploaded",
                "p_metadata": {"title": title},
            }).execute()

    except Exception as exc:
        logger.exception("❌ Document processing failed [material_id=%s]: %s", material_id, exc)
        error_message = _friendly_processing_error(exc)
        await sb.table("materials").update({
            "status": "error",
            "error_message": error_message,
        }).eq("id", material_id).execute()


def _friendly_processing_error(exc: Exception) -> str:
    message = str(exc).strip()
    lowered = message.lower()

    if not message:
        return "Something went wrong while processing this file."
    if "timed out" in lowered and ("ocr" in lowered or "tesseract" in lowered or "paddle" in lowered or "doctr" in lowered):
        return (
            "OCR took too long on this scan. Try a clearer scan, splitting large PDFs, or uploading fewer pages at once."
        )
    if "tesseract" in lowered or "paddle" in lowered or "doctr" in lowered:
        return (
            "OCR is unavailable right now, so scanned images or image-based PDFs cannot be processed."
        )
    if "password" in lowered and "pdf" in lowered:
        return "This PDF appears to be password-protected and could not be opened."
    if "embedding" in lowered and ("not found" in lowered or "not_found" in lowered):
        return (
            "The configured Gemini embedding model is unavailable. "
            "Set EMBEDDING_MODEL=gemini-embedding-001 and restart the backend."
        )

    return message


def _is_embedding_quota_error(exc: Exception) -> bool:
    message = str(exc).lower()
    return (
        "resource_exhausted" in message
        or "prepayment credits are depleted" in message
        or "quota" in message
        or "429" in message
    )
