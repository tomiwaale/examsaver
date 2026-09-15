"""Speech-to-text for recorded notes, via Deepgram's pre-recorded API.

Why Deepgram and not the Gemini path already in this codebase: `nova-3-medical`
is trained on clinical speech. Generic ASR mangles exactly the words a medical
student needs — drug names, dosages, anatomy — and a transcript that says
"a documentin six twenty five" instead of "Augmentin 625" is worse than no
transcript, because the questions generated from it are confidently wrong. That
is as true of a pharmacology lecture as of a ward round.

Why raw httpx and not `deepgram-sdk`: one endpoint is needed. The SDK's value
is its websocket streaming client, which we deliberately do not use, and it
pins its own httpx/websockets/aiohttp ranges against a requirements file where
`supabase==2.15.1` and `httpx==0.28.1` are exact — an SDK wanting httpx<0.28
would break the Supabase client. The two vendor SDKs the backend does carry
(google-genai, firebase-admin) both earn it with auth and streaming complexity.
"""

from __future__ import annotations

import asyncio
import logging
import re
from typing import Any, Optional, Union

import httpx

from app.core.config import settings
from app.services.ai_generator.generator import GenerationUnavailableError
from app.services.transcription.models import TranscriptionResult

logger = logging.getLogger(__name__)

_DEEPGRAM_URL = "https://api.deepgram.com/v1/listen"

# Status codes worth another go. Mirrors _TRANSIENT_STATUS_CODES in the
# generator so the two vendors fail the same shape.
_TRANSIENT_STATUS = {408, 429, 500, 502, 503, 504}


def is_configured() -> bool:
    """Whether Deepgram can actually be called.

    Checked by callers so a missing key falls back to Gemini transcription
    rather than failing the upload — see `transcription_provider` in config.
    """
    return bool(settings.deepgram_api_key.strip())


def _redact_targets() -> list[str]:
    """Which redaction classes to ask for, from settings.

    Configurable because the right answer differs by setting: a ward-heavy
    deployment might accept losing doses to strip hospital numbers. The default
    does not, for the reason spelled out below.
    """
    raw = (settings.deepgram_redact or "").strip()
    return [t.strip() for t in raw.split(",") if t.strip()]


def _params(callback_url: Optional[str]) -> list[tuple[str, str]]:
    """Query params as pairs, because `redact` is repeated."""
    params: list[tuple[str, str]] = [
        ("model", settings.deepgram_model),
        ("language", "en"),
        # smart_format subsumes punctuate/paragraphs/numerals, but they are
        # passed explicitly so intent survives a change in what it implies.
        ("smart_format", "true"),
        ("punctuate", "true"),
        ("paragraphs", "true"),
        # Most of what gets recorded has more than one voice in it — a
        # lecturer taking questions, a consultant quizzing students round a
        # bed. An undiarised wall of text is nearly useless to study from, so
        # speaker separation is not a nicety here.
        ("diarize", "true"),
        ("utterances", "true"),
        # "5 mg", not "five milligrams".
        ("measurements", "true"),
        ("filler_words", "false"),
    ]

    # Redaction, deliberately narrow.
    #
    # `numbers` was here originally, to catch bed numbers and hospital numbers
    # on a ward. It was removed after testing against real output: it redacts
    # EVERY numeric token, so "co-amoxiclav 625 mg" came back as
    # "co-amoxiclav * mg". For a medical student the dose is the fact — a
    # transcript that drops doses, lab thresholds and values is worse than no
    # transcript, because the questions generated from it look authoritative
    # and are missing the only part that mattered.
    #
    # Deepgram has no patient-name redaction to reach for instead, so the
    # controls on identifiable data are the consent interstitial ("say 'the
    # patient', skip bed numbers") and retention — not this. `pci` stays
    # because it only matches card-shaped sequences and so cannot eat a dose.
    for target in _redact_targets():
        params.append(("redact", target))

    if callback_url:
        params.append(("callback", callback_url))
        params.append(("callback_method", "post"))

    return params


async def transcribe_file(
    audio: bytes,
    *,
    mime_type: str = "audio/mp4",
    callback_url: Optional[str] = None,
) -> Union[TranscriptionResult, str]:
    """Transcribe one recording.

    Returns a TranscriptionResult normally. When `callback_url` is given,
    returns Deepgram's request id instead and the result arrives later at that
    URL — which is what a long recording wants, because FastAPI BackgroundTasks
    die with the process and a Railway redeploy would otherwise strand the note.
    """
    if not is_configured():
        raise GenerationUnavailableError(
            "Transcription is not configured. Please try again later."
        )

    headers = {
        "Authorization": f"Token {settings.deepgram_api_key}",
        "Content-Type": mime_type,
    }

    timeout = httpx.Timeout(settings.deepgram_timeout_seconds, connect=10.0)

    try:
        async with httpx.AsyncClient(timeout=timeout) as client:
            resp = await client.post(
                _DEEPGRAM_URL,
                params=_params(callback_url),
                headers=headers,
                content=audio,
            )
    except httpx.TimeoutException as exc:
        raise GenerationUnavailableError(
            "Transcription timed out. Your recording is saved — try again in a moment.",
            retry_after=60,
        ) from exc
    except httpx.HTTPError as exc:
        raise GenerationUnavailableError(
            "Could not reach the transcription service. Your recording is saved.",
            retry_after=60,
        ) from exc

    _raise_for_status(resp)

    payload = resp.json()

    if callback_url:
        # Async mode: the body is just an acknowledgement.
        return str(payload.get("request_id") or "")

    return parse_response(payload)


def _raise_for_status(resp: httpx.Response) -> None:
    """Map a Deepgram error onto the two shapes the rest of the app knows.

    GenerationUnavailableError means "try again" and reaches the client as a
    503 via the handler in main.py. ValueError means "this recording will never
    work", which puts the note into `error` and refunds the minutes.
    """
    if resp.status_code < 400:
        return

    body = (resp.text or "")[:500]

    if resp.status_code in _TRANSIENT_STATUS:
        retry_after = 60
        header = resp.headers.get("Retry-After")
        if header:
            try:
                retry_after = max(1, int(float(header)))
            except ValueError:
                pass
        raise GenerationUnavailableError(
            "Transcription is busy right now. Your recording is saved — "
            "we'll keep trying.",
            retry_after=retry_after,
        )

    if resp.status_code in (401, 403):
        # A misconfigured key is our bug, not the student's, so they get the
        # generic retry copy while we get a loud log line.
        logger.error("Deepgram rejected our credentials (%s): %s", resp.status_code, body)
        raise GenerationUnavailableError(
            "Transcription is unavailable right now. Your recording is saved."
        )

    if resp.status_code == 413:
        raise ValueError(
            "This recording is too long to transcribe. Try splitting it into "
            "shorter recordings."
        )

    logger.warning("Deepgram returned %s: %s", resp.status_code, body)
    raise ValueError(
        "This recording could not be read. It may have been cut short or "
        "recorded without a working microphone."
    )


def parse_response(payload: dict[str, Any]) -> TranscriptionResult:
    """Turn Deepgram's JSON into a transcript we'd want to read.

    Kept separate from the HTTP call so it can be tested against saved fixtures
    without a network, and so the async callback handler can reuse it verbatim.
    """
    metadata = payload.get("metadata") or {}
    results = payload.get("results") or {}

    duration = float(metadata.get("duration") or 0.0)
    request_id = str(metadata.get("request_id") or "")
    model = settings.deepgram_model

    utterances = results.get("utterances") or []
    speaker_count = _count_speakers(utterances)

    transcript = ""
    if utterances and speaker_count > 1:
        transcript = _speaker_blocks(utterances)

    if not transcript.strip():
        transcript = _flat_transcript(results)

    if not transcript.strip():
        raise ValueError(
            "We couldn't hear anything in this recording. Check the microphone "
            "wasn't covered, and try again."
        )

    return TranscriptionResult(
        transcript=transcript.strip(),
        duration_seconds=duration,
        request_id=request_id,
        speaker_count=speaker_count,
        model=model,
    )


def _count_speakers(utterances: list[dict[str, Any]]) -> int:
    speakers = {u.get("speaker") for u in utterances if u.get("speaker") is not None}
    return max(1, len(speakers))


def _speaker_blocks(utterances: list[dict[str, Any]]) -> str:
    """Merge consecutive utterances from one speaker into a labelled block.

    Deepgram emits an utterance per pause, so an unmerged transcript is one
    short line per breath — technically correct and miserable to read back.
    """
    blocks: list[tuple[int, list[str]]] = []

    for utt in utterances:
        text = (utt.get("transcript") or "").strip()
        if not text:
            continue
        speaker = int(utt.get("speaker") or 0)
        if blocks and blocks[-1][0] == speaker:
            blocks[-1][1].append(text)
        else:
            blocks.append((speaker, [text]))

    return "\n\n".join(
        f"**Speaker {speaker + 1}:** {' '.join(parts)}" for speaker, parts in blocks
    )


def _flat_transcript(results: dict[str, Any]) -> str:
    """Single-speaker fallback: paragraphs if we have them, else the raw run."""
    channels = results.get("channels") or []
    if not channels:
        return ""

    alternatives = (channels[0] or {}).get("alternatives") or []
    if not alternatives:
        return ""

    best = alternatives[0] or {}

    paragraphs = best.get("paragraphs") or {}
    paragraph_text = (paragraphs.get("transcript") or "").strip()
    if paragraph_text:
        # With diarize on, Deepgram writes its own "Speaker 0:" prefix into the
        # paragraph text. This path only runs when there is a single speaker —
        # where a label is noise anyway — and the label it writes is
        # zero-indexed, so it would read "Speaker 0" to the student.
        return _strip_speaker_labels(paragraph_text)

    return (best.get("transcript") or "").strip()


_SPEAKER_LABEL = re.compile(r"^\s*Speaker\s+\d+:\s*", re.MULTILINE)


def _strip_speaker_labels(text: str) -> str:
    return _SPEAKER_LABEL.sub("", text).strip()


async def transcribe_path(
    file_path: str,
    *,
    mime_type: str = "audio/mp4",
    callback_url: Optional[str] = None,
) -> Union[TranscriptionResult, str]:
    """transcribe_file, but reading the bytes off the event loop."""
    audio = await asyncio.to_thread(_read_bytes, file_path)
    return await transcribe_file(audio, mime_type=mime_type, callback_url=callback_url)


def _read_bytes(file_path: str) -> bytes:
    with open(file_path, "rb") as handle:
        return handle.read()
