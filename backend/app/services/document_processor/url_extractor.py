"""
Extract text from a link instead of an uploaded file: YouTube videos,
Google Docs/Sheets/Slides, a direct audio/video URL, or a generic webpage.

Mirrors extract_text() in extractor.py — the caller doesn't need to care
which branch ran, only that it gets back raw_text to feed the same
chunk/embed/generate pipeline every other material goes through.
"""
from __future__ import annotations

import logging
import re
import tempfile
from pathlib import Path
from typing import Literal
from urllib.parse import urlparse

import httpx
import trafilatura

from app.services.ai_generator.generator import transcribe_media_file, transcribe_youtube
from app.services.document_processor.extractor import AUDIO_VIDEO_EXTENSIONS

logger = logging.getLogger(__name__)

UrlKind = Literal["youtube", "google_doc", "audio_video", "webpage"]

_YOUTUBE_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"}
_GOOGLE_DOC_HOSTS = {"docs.google.com"}

# A real user-agent — some sites block the default httpx client string outright.
_FETCH_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (compatible; ExamSaverBot/1.0; "
        "+https://examsaver.app)"
    )
}
_FETCH_TIMEOUT = httpx.Timeout(30.0)


def classify_url(url: str) -> UrlKind:
    host = (urlparse(url).hostname or "").lower()
    path = urlparse(url).path.lower()

    if host in _YOUTUBE_HOSTS:
        return "youtube"
    if host in _GOOGLE_DOC_HOSTS:
        return "google_doc"
    if any(path.endswith(ext) for ext in AUDIO_VIDEO_EXTENSIONS):
        return "audio_video"
    return "webpage"


async def extract_from_url(url: str) -> str:
    """Dispatch to the right extractor and return raw text."""
    kind = classify_url(url)
    if kind == "youtube":
        return await _extract_youtube(url)
    if kind == "google_doc":
        return await _extract_google_doc(url)
    if kind == "audio_video":
        return await _extract_audio_video_url(url)
    return await _extract_webpage(url)


async def _extract_youtube(url: str) -> str:
    try:
        text = await transcribe_youtube(url)
    except Exception as exc:
        raise ValueError(_friendly_youtube_error(exc)) from exc
    if not text.strip():
        raise ValueError(
            "Gemini couldn't produce a transcript for this video. It may have no "
            "spoken audio, or may be private/age-restricted."
        )
    return text


def _friendly_youtube_error(exc: Exception) -> str:
    message = str(exc).lower()
    if "private" in message or "unavailable" in message or "not found" in message:
        return "This YouTube video is private, unavailable, or doesn't exist."
    if "age" in message and "restrict" in message:
        return "This YouTube video is age-restricted and can't be processed."
    return (
        "Couldn't process this YouTube video. Make sure it's public and try again."
    )


# Google Docs/Sheets/Slides ids sit in a /d/{id}/ segment regardless of doc type.
_GOOGLE_DOC_ID_RE = re.compile(r"/d/([a-zA-Z0-9_-]+)")


async def _extract_google_doc(url: str) -> str:
    match = _GOOGLE_DOC_ID_RE.search(urlparse(url).path)
    if not match:
        raise ValueError("Couldn't find a document id in that Google Docs/Slides/Sheets link.")
    doc_id = match.group(1)
    path = urlparse(url).path.lower()

    async with httpx.AsyncClient(timeout=_FETCH_TIMEOUT, follow_redirects=True) as client:
        if "/presentation/" in path:
            # Slides has no plain-text export — export as PDF and reuse the
            # existing PDF text extraction rather than writing a new parser.
            export_url = f"https://docs.google.com/presentation/d/{doc_id}/export/pdf"
            resp = await client.get(export_url, headers=_FETCH_HEADERS)
            _raise_for_google_export(resp)
            with tempfile.NamedTemporaryFile(suffix=".pdf") as tmp:
                tmp.write(resp.content)
                tmp.flush()
                from app.services.document_processor.extractor import _extract_pdf
                return _extract_pdf(Path(tmp.name))

        export_format = "csv" if "/spreadsheets/" in path else "txt"
        export_url = f"https://docs.google.com/document/d/{doc_id}/export?format={export_format}"
        if "/spreadsheets/" in path:
            export_url = f"https://docs.google.com/spreadsheets/d/{doc_id}/export?format=csv"
        resp = await client.get(export_url, headers=_FETCH_HEADERS)
        _raise_for_google_export(resp)
        return resp.text


def _raise_for_google_export(resp: httpx.Response) -> None:
    if resp.status_code == 200:
        return
    if resp.status_code in (401, 403):
        raise ValueError(
            "Couldn't open this document. Make sure it's shared as "
            "\"Anyone with the link\" and try again."
        )
    raise ValueError(f"Couldn't open this document (Google returned {resp.status_code}).")


async def _extract_webpage(url: str) -> str:
    async with httpx.AsyncClient(timeout=_FETCH_TIMEOUT, follow_redirects=True) as client:
        try:
            resp = await client.get(url, headers=_FETCH_HEADERS)
        except httpx.HTTPError as exc:
            raise ValueError(f"Couldn't reach that page: {exc}") from exc

    if resp.status_code != 200:
        raise ValueError(f"That page returned an error (HTTP {resp.status_code}).")

    text = trafilatura.extract(resp.text, include_comments=False, include_tables=True)
    if not text or not text.strip():
        raise ValueError(
            "Couldn't extract readable text from that page — it may require "
            "JavaScript or a login to view its content."
        )
    return text


async def _extract_audio_video_url(url: str) -> str:
    ext = Path(urlparse(url).path).suffix or ".mp4"
    async with httpx.AsyncClient(timeout=httpx.Timeout(120.0), follow_redirects=True) as client:
        try:
            resp = await client.get(url, headers=_FETCH_HEADERS)
        except httpx.HTTPError as exc:
            raise ValueError(f"Couldn't download that file: {exc}") from exc

    if resp.status_code != 200:
        raise ValueError(f"Couldn't download that file (HTTP {resp.status_code}).")

    with tempfile.NamedTemporaryFile(suffix=ext) as tmp:
        tmp.write(resp.content)
        tmp.flush()
        return await transcribe_media_file(tmp.name, resp.headers.get("content-type"))
