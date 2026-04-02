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
    elif ext == ".pptx":
        return _extract_pptx(path)
    elif ext == ".docx":
        return _extract_docx(path)
    elif ext == ".ppt":
        raise ValueError(
            "Old-format .ppt files are not supported. Please open the file in PowerPoint or LibreOffice "
            "and save it as .pptx, then upload again."
        )
    else:
        # Fallback — try PDF, then raw text
        try:
            text = _extract_pdf(path)
            if text.strip():
                return text
        except Exception:
            pass

        text = path.read_text(encoding="utf-8", errors="ignore")
        if text.strip():
            return text

        raise ValueError(
            "This file type is not supported. Please upload a PDF, PowerPoint (.pptx), Word (.docx), text file, PNG, or JPG."
        )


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


def _extract_docx(path: Path) -> str:
    """Extract text from a Word .docx file."""
    from docx import Document

    doc = Document(str(path))
    parts: list[str] = []

    for para in doc.paragraphs:
        text = para.text.strip()
        if text:
            parts.append(text)

    for table in doc.tables:
        for row in table.rows:
            row_text = " | ".join(cell.text.strip() for cell in row.cells if cell.text.strip())
            if row_text:
                parts.append(row_text)

    return "\n\n".join(parts)


def _extract_pptx(path: Path) -> str:
    """Extract text from a PowerPoint .pptx file."""
    from pptx import Presentation

    prs = Presentation(str(path))
    parts: list[str] = []

    for slide in prs.slides:
        slide_texts: list[str] = []
        for shape in slide.shapes:
            if shape.has_text_frame:
                for para in shape.text_frame.paragraphs:
                    line = " ".join(run.text for run in para.runs).strip()
                    if line:
                        slide_texts.append(line)
        if slide_texts:
            parts.append("\n".join(slide_texts))

    return "\n\n".join(parts)
