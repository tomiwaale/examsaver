"""Speech-to-text for recorded notes.

`transcribe()` is the one entry point the routes use; it picks a provider from
settings and degrades to Gemini when Deepgram isn't configured, so a deploy
missing the key produces worse transcripts rather than a dead feature.
"""

from __future__ import annotations

import logging
from typing import Optional, Union

from app.core.config import settings
from app.services.transcription import deepgram
from app.services.transcription.models import TranscriptionResult

logger = logging.getLogger(__name__)

__all__ = ["TranscriptionResult", "transcribe", "active_provider"]


def active_provider() -> str:
    """Which provider a call right now would actually use."""
    if settings.transcription_provider == "deepgram" and deepgram.is_configured():
        return "deepgram"
    return "gemini"


async def transcribe(
    file_path: str,
    *,
    mime_type: str = "audio/mp4",
    declared_seconds: int = 0,
    callback_url: Optional[str] = None,
    user_id: Optional[str] = None,
) -> Union[TranscriptionResult, str]:
    """Transcribe a recording on disk.

    Returns a TranscriptionResult, or a provider request id when `callback_url`
    is set and the provider supports async delivery.
    """
    if active_provider() == "deepgram":
        return await deepgram.transcribe_path(
            file_path, mime_type=mime_type, callback_url=callback_url
        )

    # Fallback. Gemini has no callback mode, so a caller that asked for one
    # gets a synchronous answer instead — which is correct, just slower.
    logger.info("Transcribing via Gemini fallback (Deepgram not configured)")
    from app.services.ai_generator.generator import transcribe_media_file

    text = await transcribe_media_file(file_path, mime_type, user_id=user_id)
    return TranscriptionResult(
        transcript=text,
        # Gemini reports nothing about the audio's length, so the device's
        # claim is the only number available. The ledger cannot be reconciled
        # on this path — noted here because it is the one place where
        # declared_seconds is treated as truth.
        duration_seconds=float(declared_seconds),
        request_id="",
        speaker_count=1,
        model="gemini",
    )
