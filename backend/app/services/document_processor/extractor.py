"""
Document text extractor.
Supports PDF (via pdfplumber / PyMuPDF), plain text, and images (OCR via Tesseract).
"""
from __future__ import annotations

import io
import os
from pathlib import Path
from typing import Optional, Union

import pytesseract
from PIL import Image


def extract_text(file_path: Union[str, Path], mime_type: Optional[str] = None) -> str:
    """Extract plain text from a document file."""
    path = Path(file_path)
    ext = path.suffix.lower()
    mime_type = mime_type or ""

    if ext == ".pdf" or "pdf" in mime_type:
        return _extract_pdf(path)
    elif ext in (".png", ".jpg", ".jpeg", ".webp") or "image" in mime_type:
        return _extract_image(path)
    elif ext in (".txt", ".md"):
        return path.read_text(encoding="utf-8", errors="ignore")
    else:
        # Fallback — try PDF, then raw text
        try:
            return _extract_pdf(path)
        except Exception:
            return path.read_text(encoding="utf-8", errors="ignore")


def _extract_pdf(path: Path) -> str:
    """Extract text from PDF, falling back to OCR for image-based pages."""
    import fitz  # PyMuPDF

    text_parts: list[str] = []
    doc = fitz.open(str(path))

    for page in doc:
        # Try native text layer first
        t = page.get_text().strip()
        if t:
            text_parts.append(t)
        else:
            # Page has no text layer (e.g. a photo/scan) — OCR it
            pix = page.get_pixmap(dpi=200)
            img = Image.open(io.BytesIO(pix.tobytes("png")))
            ocr_text = pytesseract.image_to_string(img).strip()
            if ocr_text:
                text_parts.append(ocr_text)

    doc.close()
    return "\n\n".join(text_parts)


def _extract_image(path: Path) -> str:
    """Extract text from image using Tesseract OCR."""
    img = Image.open(path)
    return pytesseract.image_to_string(img)
