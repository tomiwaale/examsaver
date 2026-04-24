from fastapi import APIRouter

from app.services.document_processor.extractor import get_ocr_health

router = APIRouter()


@router.get("/health")
async def health_check():
    return {"status": "ok", "service": "quizify-backend"}


@router.get("/health/ocr")
async def ocr_health_check(warmup: bool = False):
    ocr = get_ocr_health(warmup_paddle=warmup)
    return {"status": "ok", "service": "quizify-backend", "ocr": ocr}
