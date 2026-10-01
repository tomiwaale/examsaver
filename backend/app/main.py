import asyncio
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api.routes import billing, cases, voice as voice_routes, challenges, chat, documents, email_campaign_drafts, flashcards, generate, health, notes, notifications, org_documents, quiz_progress, rooms, users
from app.core.config import settings
from app.core.supabase_client import close_supabase
from app.services.ai_generator.generator import GenerationUnavailableError
from app.services.document_processor.extractor import get_ocr_health

logger = logging.getLogger(__name__)


def _warm_paddle_ocr_on_startup() -> None:
    try:
        get_ocr_health(True)
    except Exception:
        logger.exception("Failed to warm PaddleOCR during startup.")


@asynccontextmanager
async def lifespan(_: FastAPI):
    configured_provider = (settings.ocr_provider or "doctr").strip().lower()
    if configured_provider not in {"paddle", "tesseract", "doctr"}:
        configured_provider = "doctr"
    if configured_provider == "paddle":
        asyncio.create_task(asyncio.to_thread(_warm_paddle_ocr_on_startup))
    elif configured_provider == "doctr":
        # Warm up Doctr OCR
        try:
            from app.services.document_processor.extractor import _get_doctr_ocr
            asyncio.create_task(asyncio.to_thread(_get_doctr_ocr))
        except Exception:
            logger.exception("Failed to warm Doctr OCR during startup.")

    # Supabase's public signing keys, so the first requests after a deploy are
    # checked locally rather than each asking Supabase Auth.
    from app.core.signing_keys import warm as warm_signing_keys
    asyncio.create_task(warm_signing_keys())

    # Audio from a run that was killed mid-transcription. The `finally` in
    # _transcribe_note cannot survive a SIGKILL, and Railway redeploys on every
    # push, so this is the layer that actually guarantees recordings do not
    # linger on disk.
    try:
        from app.api.routes.notes import purge_orphan_note_audio
        asyncio.create_task(asyncio.to_thread(purge_orphan_note_audio))
    except Exception:
        logger.exception("Failed to purge orphaned note audio during startup.")

    yield

    # Release the shared Supabase connection pools. Railway redeploys on every
    # push, and a pool left open there lingers against the project's connection
    # ceiling until the pooler reaps it.
    await close_supabase()


app = FastAPI(
    title="Quizify API",
    description="AI-powered document-to-study-material backend",
    version="1.0.0",
    lifespan=lifespan,
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.allowed_origins_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(GenerationUnavailableError)
async def _generation_unavailable_handler(_: Request, exc: GenerationUnavailableError):
    """Upstream model capacity ran out — a retryable 503, not a server bug."""
    logger.warning("AI generation unavailable: %s", exc.__cause__ or exc)
    return JSONResponse(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        content={"detail": str(exc), "retry_after": exc.retry_after},
        headers={"Retry-After": str(exc.retry_after)},
    )


# ── Routers ──────────────────────────────────────────────────────────────────
app.include_router(health.router, prefix="/api/v1", tags=["health"])
app.include_router(documents.router, prefix="/api/v1/documents", tags=["documents"])
app.include_router(generate.router, prefix="/api/v1/generate", tags=["generate"])
app.include_router(flashcards.router, prefix="/api/v1/flashcards", tags=["flashcards"])
app.include_router(quiz_progress.router, prefix="/api/v1/quiz", tags=["quiz"])
app.include_router(chat.router, prefix="/api/v1/chat", tags=["chat"])
app.include_router(notifications.router, prefix="/api/v1/notifications", tags=["notifications"])
app.include_router(billing.router, prefix="/api/v1/billing", tags=["billing"])
app.include_router(challenges.router, prefix="/api/v1/challenges", tags=["challenges"])
app.include_router(rooms.router, prefix="/api/v1/rooms", tags=["rooms"])
app.include_router(users.router, prefix="/api/v1/users", tags=["users"])
app.include_router(org_documents.router, prefix="/api/v1/org", tags=["org"])
app.include_router(notes.router, prefix="/api/v1/notes", tags=["notes"])
app.include_router(cases.router, prefix="/api/v1/cases", tags=["cases"])
app.include_router(voice_routes.router, prefix="/api/v1/voice", tags=["voice"])
app.include_router(email_campaign_drafts.router, prefix="/api/v1/admin", tags=["admin"])
