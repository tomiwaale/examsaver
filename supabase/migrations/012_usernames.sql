-- ============================================================
-- Migration 012: Usernames
-- ============================================================
-- Adds a unique @username to profiles. Usernames are lowercase,
-- 3-20 characters, letters/numbers/underscores only.
-- Existing users get a NULL username until they set one.
-- ============================================================

alter table public.profiles
  add column if not exists username text unique;

-- Case-insensitive uniqueness index
create unique index if not exists idx_profiles_username_lower
  on public.profiles (lower(username))
  where username is not null;

-- Enforce format: 3-20 chars, a-z 0-9 _
alter table public.profiles
  add constraint profiles_username_format
  check (
    username is null or
    (length(username) between 3 and 20 and username ~ '^[a-z0-9_]+$')
  );

-- ── RPC: search_users_by_username ─────────────────────────────────────────────
-- Prefix-searches usernames (case-insensitive). Returns up to 20 matches,
-- excluding the caller. Already-followed users are included so the caller
-- can see them and navigate to their profile.
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function search_users_by_username(query text)
returns table (
  id           uuid,
  display_name text,
  username     text,
  streak       integer,
  xp           integer
)
language sql stable security definer
set search_path = public
as $$
  select
    p.id,
    p.display_name,
    p.username,
    p.streak,
    p.xp
  from public.profiles p
  where p.username is not null
    and lower(p.username) like lower(query) || '%'
    and p.id != auth.uid()
  order by p.xp desc
  limit 20;
$$;
