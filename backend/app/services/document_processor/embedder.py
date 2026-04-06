"""
Embedding service — generates vector embeddings for text chunks and
stores them in Supabase (pgvector) using Gemini embeddings.
"""
from __future__ import annotations

from google import genai
from google.genai import types
from supabase import AClient

from app.core.config import settings

_client = genai.Client(api_key=settings.gemini_api_key)


def _embed_config(task_type: str) -> types.EmbedContentConfig:
    return types.EmbedContentConfig(
        task_type=task_type,
        output_dimensionality=settings.embedding_dimensions,
    )


async def embed_chunks(
    chunks: list[str],
    material_id: str,
    supabase: AClient,
) -> None:
    """Embed chunks and upsert into `document_embeddings` table."""
    batch_size = 100
    for i in range(0, len(chunks), batch_size):
        batch = chunks[i : i + batch_size]
        response = await _client.aio.models.embed_content(
            model=settings.embedding_model,
            contents=batch,
            config=_embed_config("RETRIEVAL_DOCUMENT"),
        )
        rows = [
            {
                "material_id": material_id,
                "chunk_index": i + j,
                "content": batch[j],
                "embedding": response.embeddings[j].values,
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
    response = await _client.aio.models.embed_content(
        model=settings.embedding_model,
        contents=[query],
        config=_embed_config("RETRIEVAL_QUERY"),
    )
    query_embedding = response.embeddings[0].values

    result = await supabase.rpc(
        "match_document_chunks",
        {
            "query_embedding": query_embedding,
            "match_count": top_k,
            "filter_material_id": material_id,
        },
    ).execute()

    return [row["content"] for row in (result.data or [])]
