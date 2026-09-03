import asyncio
import logging
import random
import time
from typing import Optional

from google import genai
from google.genai import types
from supabase import AClient

from app.core.config import settings
from app.services.ai_generator.generator import (
    GenerationUnavailableError,
    _is_transient,
)
from app.services.ai_logger import log_ai_call
from app.services.document_processor.embedder import similarity_search

logger = logging.getLogger(__name__)

_client = genai.Client(api_key=settings.gemini_api_key)

_SYSTEM_PROMPT = """You are ExamSaver AI, a helpful study assistant.
You answer questions ONLY based on the provided document context.
Quote or closely paraphrase the context when answering — do not add outside facts.
If the answer is not in the context, say "I couldn't find that in this document."
Be concise, clear, and educational. Use markdown formatting where helpful."""

_TOP_K = 12                       # retrieved chunks (~1000 chars each) per question
_RAW_TEXT_FALLBACK_CHARS = 60_000  # context budget when a material has no embeddings
_MAX_RETRIES = 3
_BASE_BACKOFF = 0.8
_MAX_BACKOFF = 5.0


async def chat_with_document_stream(
    question: str,
    material_id: str,
    chat_history: list[dict],
    supabase: AClient,
):
    """Answer a question grounded in the document's content, yielding text
    deltas as Gemini generates them instead of waiting for the full answer.

    Retries only cover *starting* the stream (transient failure before any
    text reached the caller) and walk the same model fallback chain as
    before. Once real answer text has been yielded, a mid-stream failure
    just ends the stream rather than silently retrying — restarting on a
    different model at that point would duplicate or contradict what the
    user has already seen.
    """

    # 1. Retrieve relevant chunks with safe fallback to raw document text.
    #    Follow-ups like "explain that more" embed poorly on their own, so fold
    #    recent user turns into the search query.
    recent_user_turns = [t["content"] for t in chat_history if t["role"] == "user"][-2:]
    search_query = "\n".join([*recent_user_turns, question])

    relevant_chunks: list[str] = []
    try:
        relevant_chunks = await similarity_search(
            query=search_query,
            material_id=material_id,
            supabase=supabase,
            top_k=_TOP_K,
        )
    except Exception as exc:
        logger.warning("Similarity search failed for material %s: %s; using raw text fallback", material_id, exc)

    if relevant_chunks:
        context = "\n\n---\n\n".join(relevant_chunks)
    else:
        context = await _raw_text_fallback(material_id, supabase)

    # 2. Build contents (multi-turn history + current question)
    contents: list[types.Content] = []
    for turn in chat_history[-10:]:
        role = "user" if turn.get("role") == "user" else "model"
        contents.append(types.Content(role=role, parts=[types.Part(text=turn.get("content") or "")]))
    contents.append(types.Content(role="user", parts=[types.Part(text=question)]))

    config = types.GenerateContentConfig(
        system_instruction=f"{_SYSTEM_PROMPT}\n\nDocument context:\n\n{context}",
        temperature=0.3,
        max_output_tokens=4096,
    )
    chain = settings.chat_model_chain

    # 3. Start the stream, retrying across the fallback chain on a transient
    #    failure before any content has gone out.
    last_exc: Optional[Exception] = None
    model_used = chain[0]
    stream = None
    for attempt in range(_MAX_RETRIES + 1):
        model_used = chain[min(max(attempt - 1, 0), len(chain) - 1)]

        if attempt:
            wait = min(_BASE_BACKOFF * (2 ** (attempt - 1)), _MAX_BACKOFF)
            wait += random.uniform(0, wait / 2)
            logger.warning(
                "Chat stream start failed (%s) - retrying on %s in %.1fs (attempt %d/%d)",
                last_exc, model_used, wait, attempt, _MAX_RETRIES,
            )
            await asyncio.sleep(wait)

        try:
            stream = await _client.aio.models.generate_content_stream(
                model=model_used,
                contents=contents,
                config=config,
            )
            break
        except Exception as exc:
            if not _is_transient(exc):
                raise
            last_exc = exc
    else:
        raise GenerationUnavailableError(
            "The AI chat service is busy right now. Please try again in a moment."
        ) from last_exc

    # 4. Yield deltas as they arrive.
    start = time.monotonic()
    total_tokens = 0
    async for chunk in stream:
        if chunk.text:
            yield chunk.text
        if chunk.usage_metadata and chunk.usage_metadata.total_token_count:
            total_tokens = chunk.usage_metadata.total_token_count

    duration_ms = int((time.monotonic() - start) * 1000)
    asyncio.create_task(asyncio.to_thread(
        log_ai_call,
        action_type="chat",
        model=model_used,
        tokens_used=total_tokens,
        duration_ms=duration_ms,
        material_id=material_id,
    ))


async def _raw_text_fallback(material_id: str, supabase: AClient) -> str:
    result = await supabase.table("materials") \
        .select("raw_text") \
        .eq("id", material_id) \
        .single() \
        .execute()
    raw = (result.data or {}).get("raw_text") or ""
    return raw[:_RAW_TEXT_FALLBACK_CHARS]
