"""
Document text extractor.
Supports PDF, plain text, and images with OCR provider fallback.
"""
from __future__ import annotations

import logging
import re
import signal
import shutil
import tempfile
import threading
import warnings
import zipfile
from pathlib import Path
from typing import Any, Optional, Union
from xml.etree import ElementTree as ET

import pytesseract
from PIL import Image, ImageOps

from app.core.config import settings

logger = logging.getLogger(__name__)
_PADDLE_OCR = None
_PADDLE_IMPORT_ERROR: Optional[Exception] = None
_PADDLE_INIT_LOCK = threading.Lock()
_DOCTR_OCR = None
_DOCTR_IMPORT_ERROR: Optional[Exception] = None
_DOCTR_INIT_LOCK = threading.Lock()
_SCANNED_PDF_RENDER_DPI = 200
_MAX_OCR_IMAGE_SIDE = 1600
_DEFAULT_OCR_PROVIDER = "doctr"
_DEFAULT_PADDLE_TEXT_DET_LIMIT_SIDE_LEN = 960
_PADDLE_RETRY_MAX_SIDE = 1200
_TESSERACT_RETRY_MAX_SIDE = 1200
_DOCTR_RETRY_MAX_SIDE = 1200


def _configure_dependency_warning_filters() -> None:
    # PaddleX 3.5.x emits this harmless warning under our pinned Pydantic 2.7.x
    # because one of its internal config models uses a `model_kwargs` field.
    warnings.filterwarnings(
        "ignore",
        message=r'Field "model_kwargs" has conflict with protected namespace "model_"\.',
        category=UserWarning,
        module=r"pydantic\._internal\._fields",
    )
    warnings.filterwarnings(
        "ignore",
        message=r"No ccache found\..*",
        category=UserWarning,
        module=r"paddle\.utils\.cpp_extension\.extension_utils",
    )


def _configure_dependency_log_levels() -> None:
    # PaddleX logs model bootstrap at INFO; we only want actionable warnings/errors.
    logging.getLogger("paddlex").setLevel(logging.WARNING)


_configure_dependency_warning_filters()
_configure_dependency_log_levels()


class OCRTimeoutError(TimeoutError):
    """Raised when OCR work exceeds the allowed deadline."""


def _get_paddle_det_limit_side_len() -> int:
    return max(
        320,
        int(
            settings.ocr_paddle_det_limit_side_len
            or _DEFAULT_PADDLE_TEXT_DET_LIMIT_SIDE_LEN
        ),
    )


def _get_paddle_cpu_threads() -> int:
    return max(1, int(settings.ocr_paddle_cpu_threads or 0))


def _normalize_ocr_provider(provider: Optional[str]) -> str:
    normalized = (provider or _DEFAULT_OCR_PROVIDER).strip().lower()
    if normalized not in {"paddle", "tesseract", "doctr"}:
        return _DEFAULT_OCR_PROVIDER
    return normalized


def _get_ocr_provider_chain(provider: Optional[str] = None) -> list[str]:
    configured_provider = _normalize_ocr_provider(provider)
    if configured_provider == "paddle":
        return ["paddle", "tesseract", "doctr"]
    if configured_provider == "tesseract":
        return ["tesseract", "paddle", "doctr"]
    return ["doctr", "paddle", "tesseract"]


def get_ocr_health(warmup_paddle: bool = False) -> dict[str, object]:
    """Return OCR provider availability for diagnostics."""
    configured_provider = _normalize_ocr_provider(settings.ocr_provider)

    tesseract_available = False
    tesseract_error = ""
    try:
        _ = pytesseract.get_tesseract_version()
        tesseract_available = True
    except Exception as exc:  # pragma: no cover - depends on runtime binary
        tesseract_error = str(exc)

    paddle_loaded = _PADDLE_OCR is not None
    paddle_available = paddle_loaded
    paddle_error = str(_PADDLE_IMPORT_ERROR) if _PADDLE_IMPORT_ERROR else ""

    if not paddle_available:
        if warmup_paddle:
            paddle_available = _get_paddle_ocr() is not None
            paddle_loaded = _PADDLE_OCR is not None
            if _PADDLE_IMPORT_ERROR:
                paddle_error = str(_PADDLE_IMPORT_ERROR)
        else:
            try:
                from paddleocr import PaddleOCR  # noqa: F401
                paddle_available = True
            except Exception as exc:
                paddle_error = str(exc)

    doctr_loaded = _DOCTR_OCR is not None
    doctr_available = doctr_loaded
    doctr_error = str(_DOCTR_IMPORT_ERROR) if _DOCTR_IMPORT_ERROR else ""

    if not doctr_available:
        try:
            from doctr.models import ocr_predictor  # noqa: F401
            doctr_available = True
        except Exception as exc:
            doctr_error = str(exc)

    return {
        "configured_provider": configured_provider,
        "providers": {
            "paddle": {
                "available": paddle_available,
                "loaded": paddle_loaded,
                "language": settings.ocr_language,
                "detection_model": settings.ocr_paddle_detection_model_name or None,
                "recognition_model": settings.ocr_paddle_recognition_model_name or None,
                "cpu_threads": _get_paddle_cpu_threads(),
                "error": paddle_error or None,
            },
            "tesseract": {
                "available": tesseract_available,
                "binary_found": shutil.which("tesseract") is not None,
                "error": tesseract_error or None,
            },
            "doctr": {
                "available": doctr_available,
                "loaded": doctr_loaded,
                "model": settings.ocr_doctr_model,
                "recognition_model": settings.ocr_doctr_recognition_model,
                "error": doctr_error or None,
            },
        },
        "fallback_chain": _get_ocr_provider_chain(configured_provider),
    }


AUDIO_VIDEO_EXTENSIONS = (".m4a", ".mp3", ".wav", ".mp4", ".mov", ".webm")


async def extract_text(file_path: Union[str, Path], mime_type: Optional[str] = None) -> str:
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
    elif ext in AUDIO_VIDEO_EXTENSIONS or "audio" in mime_type or "video" in mime_type:
        # Delegates to Gemini (the only AI vendor already in this codebase)
        # rather than adding a separate transcription vendor like Whisper.
        from app.services.ai_generator.generator import transcribe_media_file
        return await transcribe_media_file(str(path), mime_type or None)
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
    (scanned/image-only), falls back to pypdfium2 rendering + OCR.
    """
    import pdfplumber
    import pypdfium2 as pdfium

    text_parts: list[str] = []
    pdf_doc = pdfium.PdfDocument(str(path))

    with pdfplumber.open(str(path)) as pdf:
        total_pages = len(pdf.pages)
        for i, page in enumerate(pdf.pages):
            t = page.extract_text()
            cleaned_page_text = _clean_ocr_text(t or "")
            if cleaned_page_text and not _should_force_ocr_for_page(cleaned_page_text):
                text_parts.append(cleaned_page_text)
            else:
                # Scanned page — render to image and OCR
                logger.info(
                    "Running OCR on scanned PDF page %s/%s [%s]",
                    i + 1,
                    total_pages,
                    path.name,
                )
                pdfium_page = pdf_doc[i]
                bitmap = pdfium_page.render(scale=_SCANNED_PDF_RENDER_DPI / 72)
                img = bitmap.to_pil()
                ocr_text = _ocr_image(img).strip()
                if ocr_text:
                    text_parts.append(ocr_text)

    pdf_doc.close()
    return "\n\n".join(text_parts)


def _extract_image(path: Path) -> str:
    """Extract text from image using configured OCR provider with fallback."""
    img = Image.open(path)
    return _ocr_image(img)


def _ocr_image(img: Image.Image) -> str:
    for provider in _get_ocr_provider_chain(settings.ocr_provider):
        processed = _preprocess_for_ocr(img, provider=provider)
        if provider == "paddle":
            text = _extract_with_paddle(processed)
        elif provider == "tesseract":
            text = _extract_with_tesseract(processed)
        else:
            text = _extract_with_doctr(processed)

        cleaned = _clean_ocr_text(text)
        if cleaned:
            return cleaned

    return ""


def _extract_with_tesseract(img: Image.Image) -> str:
    timeout_seconds = max(1, int(settings.ocr_tesseract_timeout_seconds or 0))

    try:
        return _run_tesseract_once(img, timeout_seconds)
    except OCRTimeoutError:
        retry_img = _resize_for_ocr(img, max_side=_TESSERACT_RETRY_MAX_SIDE)
        if retry_img.size == img.size:
            logger.warning(
                "Tesseract timed out after %ss on image size %sx%s.",
                timeout_seconds,
                img.size[0],
                img.size[1],
            )
            return ""

        logger.warning(
            "Tesseract timed out after %ss on image size %sx%s. Retrying at %sx%s.",
            timeout_seconds,
            img.size[0],
            img.size[1],
            retry_img.size[0],
            retry_img.size[1],
        )
        try:
            return _run_tesseract_once(retry_img, timeout_seconds)
        except OCRTimeoutError:
            logger.warning(
                "Tesseract timed out again after %ss on downsized image %sx%s.",
                timeout_seconds,
                retry_img.size[0],
                retry_img.size[1],
            )
            return ""


def _run_tesseract_once(img: Image.Image, timeout_seconds: int) -> str:
    # psm 6 works better for most scanned document blocks than generic defaults.
    try:
        return pytesseract.image_to_string(
            img,
            config="--oem 3 --psm 6",
            timeout=timeout_seconds,
        )
    except RuntimeError as exc:
        lowered = str(exc).lower()
        if "time" in lowered and "out" in lowered:
            raise OCRTimeoutError(
                f"Tesseract OCR timed out after {timeout_seconds}s"
            ) from exc
        raise


def _extract_with_paddle(img: Image.Image) -> str:
    try:
        paddle = _run_with_timeout(
            _get_paddle_ocr,
            settings.ocr_paddle_init_timeout_seconds,
        )
    except OCRTimeoutError:
        logger.warning(
            "PaddleOCR initialization timed out after %ss, falling back to Tesseract.",
            settings.ocr_paddle_init_timeout_seconds,
        )
        return ""
    if paddle is None:
        if _PADDLE_IMPORT_ERROR:
            logger.warning(
                "PaddleOCR unavailable (%s), falling back to Tesseract.",
                _PADDLE_IMPORT_ERROR,
            )
        return ""

    retry_img = _resize_for_ocr(img, max_side=_PADDLE_RETRY_MAX_SIDE)
    attempts = [img]
    if retry_img.size != img.size:
        attempts.append(retry_img)

    for index, attempt_img in enumerate(attempts):
        with tempfile.NamedTemporaryFile(suffix=".png") as tmp:
            attempt_img.convert("RGB").save(tmp.name, format="PNG")
            try:
                result = _run_with_timeout(
                    lambda: _predict_with_paddle(paddle, tmp.name),
                    settings.ocr_timeout_seconds,
                )
            except OCRTimeoutError:
                if index + 1 < len(attempts):
                    next_img = attempts[index + 1]
                    logger.warning(
                        "PaddleOCR timed out after %ss on image size %sx%s. Retrying at %sx%s before Tesseract fallback.",
                        settings.ocr_timeout_seconds,
                        attempt_img.size[0],
                        attempt_img.size[1],
                        next_img.size[0],
                        next_img.size[1],
                    )
                    continue

                logger.warning(
                    "PaddleOCR timed out again after %ss on image size %sx%s, falling back to Tesseract.",
                    settings.ocr_timeout_seconds,
                    attempt_img.size[0],
                    attempt_img.size[1],
                )
                return ""

        text = _extract_paddle_text(result).strip()
        if text:
            return text

        if index + 1 < len(attempts):
            next_img = attempts[index + 1]
            logger.warning(
                "PaddleOCR returned empty text on image size %sx%s. Retrying at %sx%s before Tesseract fallback.",
                attempt_img.size[0],
                attempt_img.size[1],
                next_img.size[0],
                next_img.size[1],
            )
            continue

        logger.warning(
            "PaddleOCR returned empty text after all retries, falling back to Tesseract."
        )
        return ""

    return ""


def _predict_with_paddle(paddle: Any, image_path: str) -> Any:
    det_limit_side_len = _get_paddle_det_limit_side_len()
    if hasattr(paddle, "predict"):
        return paddle.predict(
            image_path,
            use_doc_orientation_classify=False,
            use_doc_unwarping=False,
            use_textline_orientation=False,
            text_det_limit_side_len=det_limit_side_len,
            text_det_limit_type="max",
        )

    try:
        return paddle.ocr(image_path, cls=False)
    except TypeError:
        return paddle.ocr(image_path)


def _extract_with_doctr(img: Image.Image) -> str:
    try:
        doctr_ocr = _run_with_timeout(
            _get_doctr_ocr,
            settings.ocr_timeout_seconds,
        )
    except OCRTimeoutError:
        logger.warning(
            "Doctr OCR initialization timed out after %ss, falling back to the next OCR provider.",
            settings.ocr_timeout_seconds,
        )
        return ""
    if doctr_ocr is None:
        if _DOCTR_IMPORT_ERROR:
            logger.warning(
                "Doctr OCR unavailable (%s), falling back to the next OCR provider.",
                _DOCTR_IMPORT_ERROR,
            )
        return ""

    retry_img = _resize_for_ocr(img, max_side=_DOCTR_RETRY_MAX_SIDE)
    attempts = [img]
    if retry_img.size != img.size:
        attempts.append(retry_img)

    for index, attempt_img in enumerate(attempts):
        try:
            result = _run_with_timeout(
                lambda: _predict_with_doctr(doctr_ocr, attempt_img),
                settings.ocr_timeout_seconds,
            )
        except OCRTimeoutError:
            if index + 1 < len(attempts):
                next_img = attempts[index + 1]
                logger.warning(
                    "Doctr OCR timed out after %ss on image size %sx%s. Retrying at %sx%s before provider fallback.",
                    settings.ocr_timeout_seconds,
                    attempt_img.size[0],
                    attempt_img.size[1],
                    next_img.size[0],
                    next_img.size[1],
                )
                continue

            logger.warning(
                "Doctr OCR timed out again after %ss on image size %sx%s.",
                settings.ocr_timeout_seconds,
                attempt_img.size[0],
                attempt_img.size[1],
            )
            return ""

        text = _extract_doctr_text(result).strip()
        if text:
            return text

        if index + 1 < len(attempts):
            next_img = attempts[index + 1]
            logger.warning(
                "Doctr OCR returned empty text on image size %sx%s. Retrying at %sx%s before provider fallback.",
                attempt_img.size[0],
                attempt_img.size[1],
                next_img.size[0],
                next_img.size[1],
            )
            continue

        logger.warning(
            "Doctr OCR returned empty text after all retries."
        )
        return ""

    return ""


def _predict_with_doctr(doctr_ocr: Any, img: Image.Image) -> Any:
    import numpy as np

    img_array = np.asarray(img.convert("RGB"), dtype=np.uint8)
    return doctr_ocr([img_array])


def _extract_doctr_text(result: Any) -> str:
    if not result:
        return ""

    render = getattr(result, "render", None)
    if callable(render):
        try:
            rendered = str(render()).strip()
        except Exception:
            rendered = ""
        if rendered:
            return rendered

    if not hasattr(result, "pages"):
        return ""

    pages: list[str] = []
    for page in result.pages:
        blocks: list[str] = []
        if hasattr(page, "blocks"):
            for block in page.blocks:
                lines: list[str] = []
                if hasattr(block, "lines"):
                    for line in block.lines:
                        if hasattr(line, "words"):
                            words = [
                                str(word.value).strip()
                                for word in line.words
                                if hasattr(word, "value") and str(word.value).strip()
                            ]
                            if words:
                                lines.append(" ".join(words))
                if lines:
                    blocks.append("\n".join(lines))
        if blocks:
            pages.append("\n\n".join(blocks))
    return "\n\n".join(pages)


def _get_doctr_ocr():
    global _DOCTR_OCR, _DOCTR_IMPORT_ERROR

    if _DOCTR_OCR is not None:
        return _DOCTR_OCR
    if _DOCTR_IMPORT_ERROR is not None:
        return None

    with _DOCTR_INIT_LOCK:
        try:
            if _DOCTR_OCR is not None:
                return _DOCTR_OCR
            if _DOCTR_IMPORT_ERROR is not None:
                return None

            from doctr.models import ocr_predictor

            model_name = settings.ocr_doctr_model.strip() or "db_resnet50"
            recognition_model_name = (
                settings.ocr_doctr_recognition_model.strip()
                or "crnn_vgg16_bn"
            )
            _DOCTR_OCR = ocr_predictor(
                pretrained=True,
                det_arch=model_name,
                reco_arch=recognition_model_name,
                assume_straight_pages=True,
                preserve_aspect_ratio=True,
                symmetric_pad=True,
            )
            return _DOCTR_OCR
        except ImportError as exc:
            _DOCTR_IMPORT_ERROR = exc
            return None
        except RuntimeError as exc:
            # Handle numpy compatibility issues
            if "numpy" in str(exc).lower():
                _DOCTR_IMPORT_ERROR = Exception(
                    "Doctr requires a compatible numpy build. "
                    "Install the pinned backend requirements and restart the app."
                )
            else:
                _DOCTR_IMPORT_ERROR = exc
            return None
        except OCRTimeoutError:
            raise
        except Exception as exc:
            _DOCTR_IMPORT_ERROR = exc
            return None


def _preprocess_for_ocr(img: Image.Image, provider: str) -> Image.Image:
    """Provider-aware preprocessing to keep handwritten scans legible."""
    import numpy as np

    if provider == "doctr":
        # Doctr expects RGB images, so keep it in color and just resize
        rgb = ImageOps.exif_transpose(img).convert("RGB")
        return _resize_for_ocr(rgb)

    gray = ImageOps.exif_transpose(img).convert("L")
    gray = _resize_for_ocr(gray)

    if provider == "paddle":
        return ImageOps.autocontrast(gray)

    arr = np.array(gray)
    # Adaptive-ish binarization around page mean helps faint scanned text.
    threshold = max(140, min(210, int(arr.mean())))
    bin_arr = np.where(arr > threshold, 255, 0).astype("uint8")
    return Image.fromarray(bin_arr, mode="L")


def _resize_for_ocr(img: Image.Image, max_side: int = _MAX_OCR_IMAGE_SIDE) -> Image.Image:
    width, height = img.size
    largest_side = max(width, height)
    if largest_side <= max_side:
        return img

    scale = max_side / float(largest_side)
    new_size = (
        max(1, int(round(width * scale))),
        max(1, int(round(height * scale))),
    )
    return img.resize(new_size, Image.Resampling.LANCZOS)


def _clean_ocr_text(text: str) -> str:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if not lines:
        return ""

    # Remove common scanner watermark noise when repeated heavily.
    filtered = [line for line in lines if line.lower() != "scanned with camscanner"]
    if not filtered:
        filtered = lines

    # Keep first occurrences while removing excessive consecutive duplicates.
    deduped: list[str] = []
    prev = ""
    repeat_count = 0
    for line in filtered:
        if line.lower() == prev.lower():
            repeat_count += 1
            if repeat_count > 1:
                continue
        else:
            prev = line
            repeat_count = 0
        deduped.append(line)
    return "\n".join(deduped)


def _should_force_ocr_for_page(text: str) -> bool:
    lowered = text.lower()
    if "scanned with camscanner" in lowered:
        return True

    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if not lines:
        return True

    unique_lines = {line.lower() for line in lines}
    repeated_ratio = 1.0 - (len(unique_lines) / max(1, len(lines)))
    if repeated_ratio > 0.55:
        return True

    alphabetic_chars = sum(ch.isalpha() for ch in text)
    if alphabetic_chars < 40 and len(lines) <= 5:
        return True

    return False


def _get_paddle_ocr():
    global _PADDLE_OCR, _PADDLE_IMPORT_ERROR

    if _PADDLE_OCR is not None:
        return _PADDLE_OCR
    if _PADDLE_IMPORT_ERROR is not None:
        return None

    with _PADDLE_INIT_LOCK:
        try:
            if _PADDLE_OCR is not None:
                return _PADDLE_OCR
            if _PADDLE_IMPORT_ERROR is not None:
                return None

            from paddleocr import PaddleOCR

            det_limit_side_len = _get_paddle_det_limit_side_len()
            detection_model_name = settings.ocr_paddle_detection_model_name.strip() or None
            recognition_model_name = settings.ocr_paddle_recognition_model_name.strip() or None
            paddle_kwargs: dict[str, Any] = {
                "use_doc_orientation_classify": False,
                "use_doc_unwarping": False,
                "use_textline_orientation": False,
                "text_det_limit_side_len": det_limit_side_len,
                "text_det_limit_type": "max",
                "cpu_threads": _get_paddle_cpu_threads(),
            }
            if detection_model_name is not None:
                paddle_kwargs["text_detection_model_name"] = detection_model_name
            if recognition_model_name is not None:
                paddle_kwargs["text_recognition_model_name"] = recognition_model_name
            if detection_model_name is None and recognition_model_name is None:
                paddle_kwargs["lang"] = settings.ocr_language

            try:
                _PADDLE_OCR = PaddleOCR(**paddle_kwargs)
            except TypeError:
                _PADDLE_OCR = PaddleOCR(
                    use_angle_cls=False,
                    lang=settings.ocr_language,
                    show_log=False,
                    det_limit_side_len=det_limit_side_len,
                    det_limit_type="max",
                    cpu_threads=_get_paddle_cpu_threads(),
                )
            return _PADDLE_OCR
        except OCRTimeoutError:
            raise
        except Exception as exc:
            _PADDLE_IMPORT_ERROR = exc
            return None


def _extract_paddle_text(result: Any) -> str:
    if isinstance(result, dict):
        return "\n".join(_extract_paddle_page_text(result))

    parts: list[str] = []
    for page in result or []:
        parts.extend(_extract_paddle_page_text(page))
    return "\n".join(parts)


def _extract_paddle_page_text(page: Any) -> list[str]:
    mapping_texts = _extract_paddle_texts_from_mapping(page)
    if mapping_texts:
        return mapping_texts

    page_json = getattr(page, "json", None)
    if isinstance(page_json, dict):
        mapping_texts = _extract_paddle_texts_from_mapping(page_json.get("res"))
        if mapping_texts:
            return mapping_texts

    if isinstance(page, (list, tuple)):
        parts: list[str] = []
        for line in page:
            if not line or len(line) < 2:
                continue
            text_info = line[1]
            if isinstance(text_info, (list, tuple)) and text_info:
                text = str(text_info[0]).strip()
                if text:
                    parts.append(text)
        return parts

    return []


def _extract_paddle_texts_from_mapping(value: Any) -> list[str]:
    if not isinstance(value, dict):
        return []

    texts = value.get("rec_texts")
    if not isinstance(texts, list):
        return []

    cleaned: list[str] = []
    for item in texts:
        if isinstance(item, (list, tuple)) and item:
            text = str(item[0]).strip()
        else:
            text = str(item).strip()
        if text:
            cleaned.append(text)
    return cleaned


def _run_with_timeout(func, timeout_seconds: int):
    seconds = int(timeout_seconds or 0)
    if seconds <= 0:
        return func()
    if not hasattr(signal, "SIGALRM"):
        return func()
    if threading.current_thread() is not threading.main_thread():
        return func()

    previous_handler = signal.getsignal(signal.SIGALRM)

    def _handle_timeout(_signum, _frame):
        raise OCRTimeoutError(f"OCR timed out after {seconds}s")

    signal.signal(signal.SIGALRM, _handle_timeout)
    signal.setitimer(signal.ITIMER_REAL, seconds)
    try:
        return func()
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous_handler)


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
