"""
Embedding service — generates vector embeddings for text chunks and
stores them in Supabase (pgvector) using Gemini text-embedding-004.
"""
from __future__ import annotations

from openai import AsyncOpenAI
from supabase import AClient

from app.core.config import settings

_openai = AsyncOpenAI(
    api_key=settings.gemini_api_key,
    base_url="https://generativelanguage.googleapis.com/v1beta/openai/",
)


async def embed_chunks(
    chunks: list[str],
    material_id: str,
    supabase: AClient,
) -> None:
    """Embed chunks and upsert into `document_embeddings` table."""
    # Batch embed (max 2048 inputs per request)
    batch_size = 100
    for i in range(0, len(chunks), batch_size):
        batch = chunks[i : i + batch_size]
        response = await _openai.embeddings.create(
            model=settings.embedding_model,
            input=batch,
        )
        rows = [
            {
                "material_id": material_id,
                "chunk_index": i + j,
                "content": batch[j],
                "embedding": response.data[j].embedding,
            }
            for j in range(len(batch))
        ]
        await supabase.table("document_embeddings").upsert(rows).execute()


async def similarity_search(
    query: str,
    material_id: str,
    supabase: AClient,
    top_k: int = 5,
) -> list[str]:
    """Return top_k most relevant chunks for a query."""
    response = await _openai.embeddings.create(
        model=settings.embedding_model,
        input=[query],
    )
    query_embedding = response.data[0].embedding

    result = await supabase.rpc(
        "match_document_chunks",
        {
            "query_embedding": query_embedding,
            "match_count": top_k,
            "filter_material_id": material_id,
        },
    ).execute()

    return [row["content"] for row in (result.data or [])]
