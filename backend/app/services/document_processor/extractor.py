"""
Document text extractor.
Supports PDF (via pdfplumber / PyMuPDF), plain text, and images (OCR via Tesseract).
"""
from __future__ import annotations

import re
import zipfile
from pathlib import Path
from typing import Optional, Union
from xml.etree import ElementTree as ET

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
    """Extract text from PDF.

    Uses pdfplumber for text-layer PDFs. For pages with no extractable text
    (scanned/image-only), falls back to pypdfium2 rendering + Tesseract OCR.
    """
    import pdfplumber
    import pypdfium2 as pdfium

    text_parts: list[str] = []
    pdf_doc = pdfium.PdfDocument(str(path))

    with pdfplumber.open(str(path)) as pdf:
        for i, page in enumerate(pdf.pages):
            t = page.extract_text()
            if t and t.strip():
                text_parts.append(t.strip())
            else:
                # Scanned page — render to image and OCR
                pdfium_page = pdf_doc[i]
                bitmap = pdfium_page.render(scale=200 / 72)  # ~200 dpi
                img = bitmap.to_pil()
                ocr_text = pytesseract.image_to_string(img).strip()
                if ocr_text:
                    text_parts.append(ocr_text)

    pdf_doc.close()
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
    """Extract text from a PowerPoint .pptx file.

    Uses python-pptx when available, but falls back to parsing the OpenXML
    zip contents directly so uploads still work in lighter environments.
    """
    try:
        from pptx import Presentation
    except ModuleNotFoundError:
        return _extract_pptx_from_xml(path)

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


def _extract_pptx_from_xml(path: Path) -> str:
    """Extract text from a .pptx by reading slide XML directly."""
    slide_pattern = re.compile(r"^ppt/slides/slide(\d+)\.xml$")
    namespaces = {"a": "http://schemas.openxmlformats.org/drawingml/2006/main"}
    parts: list[str] = []

    with zipfile.ZipFile(path) as archive:
        slide_names = sorted(
            (
                name for name in archive.namelist()
                if slide_pattern.match(name)
            ),
            key=lambda name: int(slide_pattern.match(name).group(1)),
        )

        for slide_name in slide_names:
            root = ET.fromstring(archive.read(slide_name))
            slide_texts = [
                node.text.strip()
                for node in root.findall(".//a:t", namespaces)
                if node.text and node.text.strip()
            ]
            if slide_texts:
                parts.append("\n".join(slide_texts))

    return "\n\n".join(parts)
