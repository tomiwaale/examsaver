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

_SYSTEM_PROMPT = """You are Quizify AI, a helpful study assistant.
You answer questions ONLY based on the provided document context.
If the answer is not in the context, say "I couldn't find that in this document."
Be concise, clear, and educational. Use markdown formatting where helpful."""


async def chat_with_document(
    question: str,
    material_id: str,
    chat_history: list[dict],
    supabase: AClient,
) -> str:
    """Answer a question grounded in the document's content."""

    # 1. Retrieve relevant chunks
    relevant_chunks = await similarity_search(
        query=question,
        material_id=material_id,
        supabase=supabase,
        top_k=5,
    )
    context = "\n\n---\n\n".join(relevant_chunks)

    # 2. Build contents (multi-turn history + current question)
    contents: list[types.Content] = []
    for turn in chat_history[-10:]:
        role = "user" if turn["role"] == "user" else "model"
        contents.append(types.Content(role=role, parts=[types.Part(text=turn["content"])]))
    contents.append(types.Content(role="user", parts=[types.Part(text=question)]))

    # 3. Generate answer
    start = time.monotonic()
    response = await _client.aio.models.generate_content(
        model=settings.generation_model,
        contents=contents,
        config=types.GenerateContentConfig(
            system_instruction=f"{_SYSTEM_PROMPT}\n\nDocument context:\n\n{context}",
            temperature=0.3,
            max_output_tokens=1024,
        ),
    )
    duration_ms = int((time.monotonic() - start) * 1000)
    tokens = response.usage_metadata.total_token_count if response.usage_metadata else 0
    log_ai_call(
        action_type="chat",
        model=settings.generation_model,
        tokens_used=tokens,
        duration_ms=duration_ms,
        material_id=material_id,
    )
    return response.text or "Sorry, I couldn't generate a response."
