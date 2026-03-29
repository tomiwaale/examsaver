-- ============================================================
-- Migration 003: Phone number support for contacts-based
-- friend discovery.
-- ============================================================

-- Add phone column to profiles (nullable — users opt in)
alter table public.profiles
  add column if not exists phone text;

-- Index for fast phone lookups
create index if not exists idx_profiles_phone
  on public.profiles (phone)
  where phone is not null;

-- ── RPC: find_users_by_phones ─────────────────────────────────────────────────
-- Takes an array of normalised phone numbers (digits only, e.g. '14155551234')
-- and returns matching profiles, excluding:
--   • the caller themselves
--   • users the caller already follows
--
-- Uses SECURITY DEFINER so the caller only sees the filtered result set;
-- the raw phone column values of other users are never returned.
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function find_users_by_phones(phone_numbers text[])
returns table (
  id           uuid,
  display_name text,
  streak       integer,
  xp           integer
)
language sql stable security definer
set search_path = public
as $$
  select
    p.id,
    p.display_name,
    p.streak,
    p.xp
  from public.profiles p
  where p.phone = any(phone_numbers)
    and p.id != auth.uid()
    and not exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = p.id
    );
$$;
