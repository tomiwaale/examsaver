-- ============================================================
-- Migration 011: Email-based friend discovery
-- ============================================================
-- Adds an RPC that matches device contact emails against the
-- profiles.email column, mirroring the phone-based discovery
-- in migration 003. The caller's own email and already-followed
-- users are always excluded.
-- ============================================================

create or replace function find_users_by_emails(email_addresses text[])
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
  where lower(p.email) = any(
          select lower(e) from unnest(email_addresses) as e
        )
    and p.id != auth.uid()
    and not exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = p.id
    );
$$;
