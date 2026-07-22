"""
RAG-based chat engine.
Uses similarity search to retrieve relevant document chunks, then
feeds them as context to Gemini for grounded Q&A.
"""
from __future__ import annotations

import time

from google import genai
from google.genai import types
from supabase import AClient

from app.core.config import settings
from app.services.document_processor.embedder import similarity_search
from app.services.ai_logger import log_ai_call

_client = genai.Client(api_key=settings.gemini_api_key)

_SYSTEM_PROMPT = """You are ExamSaver AI, a helpful study assistant.
You answer questions ONLY based on the provided document context.
Quote or closely paraphrase the context when answering — do not add outside facts.
If the answer is not in the context, say "I couldn't find that in this document."
Be concise, clear, and educational. Use markdown formatting where helpful."""

_TOP_K = 12                       # retrieved chunks (~1000 chars each) per question
_RAW_TEXT_FALLBACK_CHARS = 60_000  # context budget when a material has no embeddings


async def chat_with_document(
    question: str,
    material_id: str,
    chat_history: list[dict],
    supabase: AClient,
) -> str:
    """Answer a question grounded in the document's content."""

    # 1. Retrieve relevant chunks. Follow-ups like "explain that more" embed
    #    poorly on their own, so fold recent user turns into the search query.
    recent_user_turns = [t["content"] for t in chat_history if t["role"] == "user"][-2:]
    search_query = "\n".join([*recent_user_turns, question])

    relevant_chunks = await similarity_search(
        query=search_query,
        material_id=material_id,
        supabase=supabase,
        top_k=_TOP_K,
    )
    if relevant_chunks:
        context = "\n\n---\n\n".join(relevant_chunks)
    else:
        # Material has no embeddings (e.g. embedding quota was exhausted at
        # upload) — fall back to the raw document text.
        context = await _raw_text_fallback(material_id, supabase)

    # 2. Build contents (multi-turn history + current question)
    contents: list[types.Content] = []
    for turn in chat_history[-10:]:
        role = "user" if turn["role"] == "user" else "model"
        contents.append(types.Content(role=role, parts=[types.Part(text=turn["content"])]))
    contents.append(types.Content(role="user", parts=[types.Part(text=question)]))

    # 3. Generate answer
    start = time.monotonic()
    response = await _client.aio.models.generate_content(
        model=settings.chat_model,
        contents=contents,
        config=types.GenerateContentConfig(
            system_instruction=f"{_SYSTEM_PROMPT}\n\nDocument context:\n\n{context}",
            temperature=0.3,
            # gemini-2.5-flash spends part of this budget on internal thinking
            # before it writes the answer. The pinned google-genai==1.5.0 SDK's
            # ThinkingConfig doesn't expose thinking_budget to turn that off, so
            # the ceiling is raised well past the ~2048 tokens a chat answer
            # actually needs to keep thinking from crowding out the response.
            max_output_tokens=4096,
        ),
    )
    duration_ms = int((time.monotonic() - start) * 1000)
    tokens = response.usage_metadata.total_token_count if response.usage_metadata else 0
    log_ai_call(
        action_type="chat",
        model=settings.chat_model,
        tokens_used=tokens,
        duration_ms=duration_ms,
        material_id=material_id,
    )
    return response.text or "Sorry, I couldn't generate a response."


async def _raw_text_fallback(material_id: str, supabase: AClient) -> str:
    result = await supabase.table("materials") \
        .select("raw_text") \
        .eq("id", material_id) \
        .single() \
        .execute()
    raw = (result.data or {}).get("raw_text") or ""
    return raw[:_RAW_TEXT_FALLBACK_CHARS]
