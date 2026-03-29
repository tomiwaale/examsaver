-- ============================================================
-- Quizify — Initial Schema
-- Run this in your Supabase SQL editor or via supabase db push
-- ============================================================

-- Enable pgvector for embeddings
create extension if not exists vector;

-- ── Profiles ─────────────────────────────────────────────────────────────────
create table public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  display_name  text not null,
  email         text not null,
  avatar_url    text,
  bio           text,
  streak        integer not null default 0,
  streak_last_date date,
  xp            integer not null default 0,
  subjects      text[] default '{}',
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

alter table public.profiles enable row level security;
create policy "Users can view all profiles" on public.profiles for select using (true);
create policy "Users can update own profile" on public.profiles for update using (auth.uid() = id);

-- ── Materials ─────────────────────────────────────────────────────────────────
create table public.materials (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles(id) on delete cascade,
  title         text not null,
  file_name     text,
  file_path     text,
  raw_text      text,
  status        text not null default 'processing'
                  check (status in ('processing','embedding','ready','error')),
  error_message text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

alter table public.materials enable row level security;
create policy "Users can manage own materials" on public.materials
  using (auth.uid() = user_id);

-- ── Document Embeddings (pgvector) ───────────────────────────────────────────
create table public.document_embeddings (
  id           bigserial primary key,
  material_id  uuid not null references public.materials(id) on delete cascade,
  chunk_index  integer not null,
  content      text not null,
  embedding    vector(1536),
  created_at   timestamptz not null default now()
);

create index on public.document_embeddings using ivfflat (embedding vector_cosine_ops)
  with (lists = 100);

-- RLS: only owner can access embeddings (via materials)
alter table public.document_embeddings enable row level security;
create policy "Owner access via materials" on public.document_embeddings
  using (
    exists (
      select 1 from public.materials m
      where m.id = material_id and m.user_id = auth.uid()
    )
  );

-- Match function for similarity search
create or replace function match_document_chunks(
  query_embedding   vector(1536),
  match_count       int,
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

-- ── Study Sets (MCQ / Flashcard / Fill-in-blank) ──────────────────────────────
create table public.study_sets (
  id           uuid primary key default gen_random_uuid(),
  material_id  uuid not null references public.materials(id) on delete cascade,
  type         text not null check (type in ('mcq','flashcard','fill_blank')),
  items        jsonb not null default '[]',
  created_at   timestamptz not null default now()
);

alter table public.study_sets enable row level security;
create policy "Owner access via materials" on public.study_sets
  using (
    exists (
      select 1 from public.materials m
      where m.id = material_id and m.user_id = auth.uid()
    )
  );

-- ── Summaries ─────────────────────────────────────────────────────────────────
create table public.summaries (
  id           uuid primary key default gen_random_uuid(),
  material_id  uuid not null references public.materials(id) on delete cascade,
  content      text not null,
  created_at   timestamptz not null default now(),
  unique (material_id)
);

alter table public.summaries enable row level security;
create policy "Owner access via materials" on public.summaries
  using (
    exists (
      select 1 from public.materials m
      where m.id = material_id and m.user_id = auth.uid()
    )
  );

-- ── Spaced Repetition Reviews ─────────────────────────────────────────────────
create table public.card_reviews (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles(id) on delete cascade,
  study_set_id   uuid not null references public.study_sets(id) on delete cascade,
  card_index     integer not null,
  rating         text not null check (rating in ('again','hard','good','easy')),
  next_review_at timestamptz not null,
  interval_days  integer not null default 1,
  ease_factor    float not null default 2.5,
  repetitions    integer not null default 0,
  reviewed_at    timestamptz not null default now()
);

create index on public.card_reviews (user_id, study_set_id, card_index);

alter table public.card_reviews enable row level security;
create policy "Users manage own reviews" on public.card_reviews
  using (auth.uid() = user_id);

-- ── Chat History ──────────────────────────────────────────────────────────────
create table public.chat_history (
  id           bigserial primary key,
  material_id  uuid not null references public.materials(id) on delete cascade,
  role         text not null check (role in ('user','assistant')),
  content      text not null,
  created_at   timestamptz not null default now()
);

alter table public.chat_history enable row level security;
create policy "Owner access via materials" on public.chat_history
  using (
    exists (
      select 1 from public.materials m
      where m.id = material_id and m.user_id = auth.uid()
    )
  );

-- ── Social: Follows ───────────────────────────────────────────────────────────
create table public.follows (
  follower_id  uuid not null references public.profiles(id) on delete cascade,
  following_id uuid not null references public.profiles(id) on delete cascade,
  created_at   timestamptz not null default now(),
  primary key (follower_id, following_id),
  check (follower_id <> following_id)
);

alter table public.follows enable row level security;
create policy "Authenticated users can follow" on public.follows
  for insert with check (auth.uid() = follower_id);
create policy "Users can unfollow" on public.follows
  for delete using (auth.uid() = follower_id);
create policy "Follows are public" on public.follows
  for select using (true);

-- ── Social: Activity Feed ─────────────────────────────────────────────────────
create table public.activity_feed (
  id          bigserial primary key,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  type        text not null,
  metadata    jsonb default '{}',
  created_at  timestamptz not null default now()
);

alter table public.activity_feed enable row level security;
create policy "Users see own and following activity" on public.activity_feed
  for select using (
    auth.uid() = user_id or
    exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid() and f.following_id = user_id
    )
  );

-- ── Streak buddy (shared streaks) ────────────────────────────────────────────
create table public.streak_buddies (
  user_id_1    uuid not null references public.profiles(id) on delete cascade,
  user_id_2    uuid not null references public.profiles(id) on delete cascade,
  streak_days  integer not null default 0,
  last_sync    date,
  primary key (user_id_1, user_id_2)
);

alter table public.streak_buddies enable row level security;
create policy "Users see own buddy streaks" on public.streak_buddies
  for select using (auth.uid() = user_id_1 or auth.uid() = user_id_2);

-- ── Trigger: auto-update updated_at ──────────────────────────────────────────
create or replace function update_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger trg_profiles_updated_at before update on public.profiles
  for each row execute function update_updated_at();
create trigger trg_materials_updated_at before update on public.materials
  for each row execute function update_updated_at();
