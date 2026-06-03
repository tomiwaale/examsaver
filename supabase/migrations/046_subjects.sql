create table public.subjects (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  name       text not null,
  color_hex  text not null default '#4B50C8',
  created_at timestamptz not null default now()
);

alter table public.subjects enable row level security;

create policy "users manage own subjects"
  on public.subjects for all
  using  (auth.uid() = user_id)
  with check (auth.uid() = user_id);

alter table public.materials
  add column if not exists subject_id uuid
    references public.subjects(id) on delete set null;
