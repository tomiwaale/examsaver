-- ── Spaced repetition hardening ──────────────────────────────────────────────
-- Stable flashcard ids, durable per-card review state, and append-only review
-- events so scheduling and analytics don't depend on client-side heuristics.

alter table public.card_reviews
  add column if not exists card_id text;

-- Ensure every flashcard item has a stable id persisted inside study_sets.items.
with normalized as (
  select
    ss.id,
    jsonb_agg(
      case
        when jsonb_typeof(card.value) = 'object' and card.value ? 'id' then card.value
        when jsonb_typeof(card.value) = 'object'
          then jsonb_set(card.value, '{id}', to_jsonb(gen_random_uuid()::text), true)
        else card.value
      end
      order by card.ordinality
    ) as items
  from public.study_sets ss
  cross join lateral jsonb_array_elements(ss.items) with ordinality as card(value, ordinality)
  where ss.type = 'flashcard'
  group by ss.id
)
update public.study_sets ss
set items = normalized.items
from normalized
where ss.id = normalized.id;

-- Backfill card_id on existing review-state rows from the flashcard item ids.
update public.card_reviews cr
set card_id = item.value->>'id'
from public.study_sets ss
cross join lateral jsonb_array_elements(ss.items) with ordinality as item(value, ordinality)
where ss.id = cr.study_set_id
  and ss.type = 'flashcard'
  and item.ordinality = cr.card_index + 1
  and cr.card_id is null;

-- Fallback for any legacy rows that still couldn't be resolved.
update public.card_reviews
set card_id = 'legacy:' || study_set_id::text || ':' || card_index::text
where card_id is null;

-- Old client upserts could create duplicates because there was no unique key.
with ranked as (
  select
    id,
    row_number() over (
      partition by user_id, study_set_id, card_id
      order by reviewed_at desc, id desc
    ) as rn
  from public.card_reviews
)
delete from public.card_reviews cr
using ranked
where cr.id = ranked.id
  and ranked.rn > 1;

alter table public.card_reviews
  alter column card_id set not null;

do $$
begin
  if not exists (
    select 1
    from information_schema.table_constraints
    where table_schema = 'public'
      and table_name = 'card_reviews'
      and constraint_name = 'card_reviews_user_id_study_set_id_card_id_key'
  ) then
    alter table public.card_reviews
      add constraint card_reviews_user_id_study_set_id_card_id_key
      unique (user_id, study_set_id, card_id);
  end if;
end $$;

create index if not exists card_reviews_user_due_idx
  on public.card_reviews (user_id, next_review_at);

create table if not exists public.card_review_events (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles(id) on delete cascade,
  study_set_id   uuid not null references public.study_sets(id) on delete cascade,
  card_id        text not null,
  card_index     integer not null,
  rating         text not null check (rating in ('again','hard','good','easy')),
  reviewed_at    timestamptz not null default now(),
  next_review_at timestamptz not null,
  interval_days  integer not null default 0,
  ease_factor    float not null default 2.5,
  repetitions    integer not null default 0
);

create index if not exists card_review_events_user_reviewed_idx
  on public.card_review_events (user_id, reviewed_at desc);

create index if not exists card_review_events_user_set_card_idx
  on public.card_review_events (user_id, study_set_id, card_id);

alter table public.card_review_events enable row level security;

do $$
begin
  if not exists (
    select 1
    from pg_policies
    where schemaname = 'public'
      and tablename = 'card_review_events'
      and policyname = 'Users manage own review events'
  ) then
    create policy "Users manage own review events" on public.card_review_events
      using (auth.uid() = user_id);
  end if;
end $$;

-- Seed one event per existing state row so analytics don't start empty after
-- the migration. Future reviews will append full history through the API.
insert into public.card_review_events (
  user_id,
  study_set_id,
  card_id,
  card_index,
  rating,
  reviewed_at,
  next_review_at,
  interval_days,
  ease_factor,
  repetitions
)
select
  cr.user_id,
  cr.study_set_id,
  cr.card_id,
  cr.card_index,
  cr.rating,
  cr.reviewed_at,
  cr.next_review_at,
  cr.interval_days,
  cr.ease_factor,
  cr.repetitions
from public.card_reviews cr
where not exists (
  select 1
  from public.card_review_events ev
  where ev.user_id = cr.user_id
    and ev.study_set_id = cr.study_set_id
    and ev.card_id = cr.card_id
    and ev.reviewed_at = cr.reviewed_at
);
