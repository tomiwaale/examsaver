-- Switch embedding vectors from OpenAI text-embedding-3-small (1536 dims)
-- to Gemini embeddings at 768 dims. Runtime config should use gemini-embedding-001.
-- Existing embeddings are wiped — users must re-upload materials.

-- 1. Drop the old ivfflat index (cannot alter in-place)
drop index if exists document_embeddings_embedding_idx;

-- 2. Wipe existing embeddings (incompatible dimensions)
truncate table public.document_embeddings;

-- 3. Alter the column to 768 dimensions
alter table public.document_embeddings
  alter column embedding type vector(768);

-- 4. Recreate the index for 768-dim vectors
create index on public.document_embeddings using ivfflat (embedding vector_cosine_ops)
  with (lists = 100);

-- 5. Replace the match function with 768-dim signature
create or replace function match_document_chunks(
  query_embedding    vector(768),
  match_count        int,
  filter_material_id uuid
)
returns table (
  id          bigint,
  material_id uuid,
  content     text,
  similarity  float
)
language sql stable
as $$
  select
    id, material_id, content,
    1 - (embedding <=> query_embedding) as similarity
  from public.document_embeddings
  where material_id = filter_material_id
  order by embedding <=> query_embedding
  limit match_count;
$$;
