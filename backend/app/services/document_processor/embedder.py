"""
Embedding service — generates vector embeddings for text chunks and
stores them in Supabase (pgvector) using Gemini embeddings.
"""
from __future__ import annotations

from typing import NamedTuple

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


class GroundingHit(NamedTuple):
    """One retrieved chunk plus the material it came from."""
    content: str
    material_id: str
    material_title: str
    similarity: float


async def search_user_chunks(
    query: str,
    user_id: str,
    supabase: AClient,
    top_k: int = 10,
    min_similarity: float = 0.55,
) -> list[GroundingHit]:
    """Find chunks relevant to a query across everything the user has uploaded.

    Unlike `similarity_search`, which is scoped to one material, this asks
    whether the user's own library covers a topic at all — so a topic quiz or
    a concept explanation can be grounded in their syllabus instead of the
    model's general knowledge. Returns [] when nothing clears
    `min_similarity`, which callers should treat as "fall back to general
    knowledge", not as an error.
    """
    response = await _client.aio.models.embed_content(
        model=settings.embedding_model,
        contents=[query],
        config=_embed_config("RETRIEVAL_QUERY"),
    )
    query_embedding = response.embeddings[0].values

    result = await supabase.rpc(
        "match_user_chunks",
        {
            "query_embedding": query_embedding,
            "match_count": top_k,
            "filter_user_id": user_id,
            "min_similarity": min_similarity,
        },
    ).execute()

    return [
        GroundingHit(
            content=row["content"],
            material_id=row["material_id"],
            material_title=row.get("material_title") or "Untitled",
            similarity=float(row.get("similarity") or 0.0),
        )
        for row in (result.data or [])
    ]
