import asyncio
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.routes import billing, challenges, chat, documents, flashcards, generate, health, notifications, quiz_progress, rooms, users
from app.core.config import settings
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
    yield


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
