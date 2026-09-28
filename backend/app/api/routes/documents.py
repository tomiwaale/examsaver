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
from app.core.supabase_client import get_supabase, with_db_retry

import httpx
from pydantic import BaseModel

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.document_processor.extractor import extract_text
from app.services.document_processor.chunker import chunk_text
from app.services.document_processor.embedder import embed_chunks
from app.services.document_processor.url_extractor import classify_url, extract_from_url
from app.services.notification_service import (
    notify_material_failed,
    notify_material_ready,
)
from app.services.plan_enforcement import (
    get_plan_limits,
    enforce_file_size,
    enforce_upload_quota,
    enforce_youtube_import,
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

    sb = await get_supabase()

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
    background_tasks.add_task(_qualify_referral, current_user.id, sb)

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


class UploadUrlRequest(BaseModel):
    url: str
    title: str


@router.post("/upload-url")
async def upload_document_from_url(
    req: UploadUrlRequest,
    background_tasks: BackgroundTasks,
    current_user: AuthUser = Depends(get_current_user),
):
    """Add a material from a link — YouTube, a webpage, a Google Doc/Slides/
    Sheets link, or a direct audio/video URL — instead of an uploaded file.

    There's nothing to size upfront, so this only enforces the upload-count
    quota, not enforce_file_size(); everything else (chunk/embed/status
    machine) is identical to a file upload once extraction hands back text.

    YouTube is the one link kind that is paid-only — gate it before the
    material row exists, so a free user never sees a stuck "processing" card.
    """
    sb = await get_supabase()

    limits = await get_plan_limits(current_user.id, sb)
    if classify_url(req.url) == "youtube":
        enforce_youtube_import(limits)
    enforce_upload_quota(limits)

    material_id = str(uuid.uuid4())
    await sb.table("materials").insert({
        "id": material_id,
        "user_id": current_user.id,
        "title": req.title,
        "source": "url",
        "source_url": req.url,
        "status": "processing",
    }).execute()

    background_tasks.add_task(_increment_upload_count, current_user.id, sb)
    background_tasks.add_task(_qualify_referral, current_user.id, sb)
    background_tasks.add_task(
        _process_url_document,
        url=req.url,
        material_id=material_id,
        user_id=current_user.id,
        title=req.title,
    )

    return JSONResponse({"material_id": material_id, "status": "processing"})


@router.delete("/{material_id}")
async def delete_document(
    material_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Delete a user's uploaded material and clean up stored files."""
    sb = await get_supabase()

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


async def _qualify_referral(user_id: str, sb) -> None:
    """
    A first upload is what turns a referral into a paid reward (migration 091):
    signup alone is farmable with throwaway accounts, real work is not.

    Safe to call on every upload — qualify_referral() is idempotent and exits on
    an indexed miss for users who were never referred. Failures are swallowed
    for the same reason as the upload counter above: a referral bug must never
    cost someone their document.
    """
    try:
        await sb.rpc("qualify_referral", {"p_referee": user_id}).execute()
    except Exception:
        pass


async def _process_document(
    file_path: str,
    storage_path: str,
    material_id: str,
    mime_type: Optional[str],
    user_id: str = "",
    title: str = "",
):
    """Background task: extract text, chunk, embed, store."""
    sb = await get_supabase()
    try:
        logger.info(
            "Started document processing [material_id=%s, mime_type=%s, file_path=%s]",
            material_id,
            mime_type,
            file_path,
        )
        text = await extract_text(file_path, mime_type)
        logger.info(
            "Finished text extraction [material_id=%s, characters=%s]",
            material_id,
            len(text),
        )
        await _finish_processing(
            material_id, text, sb,
            storage_path=storage_path, file_path=file_path,
            user_id=user_id, title=title,
        )
    except Exception as exc:
        logger.exception("❌ Document processing failed [material_id=%s]: %s", material_id, exc)
        error_message = _friendly_processing_error(exc)
        await _mark_material_failed(sb, material_id, error_message)
        # A silent failure is worse than a slow success: the user may have left
        # the upload screen on our own advice, so tell them it didn't work.
        try:
            await notify_material_failed(
                supabase_client=sb,
                user_id=user_id,
                material_id=material_id,
                title=title,
                reason=error_message,
            )
        except Exception as notify_exc:
            logger.warning(
                "Could not send material-failed push [material_id=%s]: %s",
                material_id,
                notify_exc,
            )


async def _process_url_document(
    url: str,
    material_id: str,
    user_id: str = "",
    title: str = "",
):
    """Background task: same as _process_document, but the text comes from a link."""
    sb = await get_supabase()
    try:
        logger.info("Started URL document processing [material_id=%s, url=%s]", material_id, url)
        text = await extract_from_url(url)
        logger.info(
            "Finished URL text extraction [material_id=%s, characters=%s]",
            material_id,
            len(text),
        )
        await _finish_processing(material_id, text, sb, user_id=user_id, title=title)
    except Exception as exc:
        logger.exception("❌ URL document processing failed [material_id=%s, url=%s]: %s", material_id, url, exc)
        error_message = _friendly_processing_error(exc)
        await _mark_material_failed(sb, material_id, error_message)
        # A silent failure is worse than a slow success: the user may have left
        # the upload screen on our own advice, so tell them it didn't work.
        try:
            await notify_material_failed(
                supabase_client=sb,
                user_id=user_id,
                material_id=material_id,
                title=title,
                reason=error_message,
            )
        except Exception as notify_exc:
            logger.warning(
                "Could not send material-failed push [material_id=%s]: %s",
                material_id,
                notify_exc,
            )


async def _finish_processing(
    material_id: str,
    text: str,
    sb,
    *,
    storage_path: Optional[str] = None,
    file_path: Optional[str] = None,
    user_id: str = "",
    title: str = "",
) -> None:
    """Shared tail once raw text is in hand: chunk, embed, mark ready.

    Everything from here on is identical regardless of whether the text came
    from an uploaded file (which also has a stored blob to clean up) or a
    link (storage_path/file_path stay None — nothing was stored).
    """
    if not text.strip():
        raise ValueError(
            "No readable text was found. Try a clearer source, or a different file/link."
        )

    # Retried because by now the expensive part — extraction, sometimes minutes
    # of OCR — is done, and a one-off timeout here used to throw all of it away.
    # Safe to repeat: it writes the same values every time.
    await with_db_retry(
        lambda: sb.table("materials").update({
            "raw_text": text,
            "status": "embedding",
        }).eq("id", material_id).execute(),
        description=f"Saving text for material {material_id}",
    )

    chunks = chunk_text(text)
    if not chunks:
        raise ValueError(
            "We extracted text, but there was not enough usable content to process."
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
    await with_db_retry(
        lambda: sb.table("materials").update(update_payload).eq("id", material_id).execute(),
        description=f"Marking material {material_id} ready",
    )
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

        if file_path:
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

    # Last, so it can only fire on a run that fully succeeded: everything above
    # can still raise and flip the material to `error`, and a "ready" push
    # followed by a failure notification would be worse than either alone.
    # Processing runs for minutes and the upload screen tells the user they are
    # free to leave, so this is what closes the loop for anyone who did.
    try:
        await notify_material_ready(
            supabase_client=sb,
            user_id=user_id,
            material_id=material_id,
            title=title,
        )
    except Exception as exc:
        logger.warning(
            "Could not send material-ready push [material_id=%s]: %s", material_id, exc
        )


async def _mark_material_failed(sb, material_id: str, error_message: str) -> None:
    """Flip a material to `error`. Never raises.

    This runs after something has already gone wrong — often the database
    itself timing out — so it can fail too. Left uncaught, that failure kept
    the material on "processing" forever and skipped the failure push that
    follows it, so the user never heard anything at all.
    """
    try:
        await with_db_retry(
            lambda: sb.table("materials").update({
                "status": "error",
                "error_message": error_message,
            }).eq("id", material_id).execute(),
            description=f"Marking material {material_id} failed",
        )
    except Exception:
        logger.exception("Could not mark material failed [material_id=%s]", material_id)


def _friendly_processing_error(exc: Exception) -> str:
    message = str(exc).strip()
    lowered = message.lower()

    # A timeout on our side, not a problem with the file. Without this the
    # user saw Postgres's raw error dict, or nothing at all for a ReadTimeout.
    if isinstance(exc, httpx.TransportError) or "57014" in lowered or "statement timeout" in lowered:
        return "We couldn't finish processing this file just now. Please upload it again."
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
