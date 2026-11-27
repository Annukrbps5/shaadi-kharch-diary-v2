create table public.diary_backups (
  user_id uuid primary key references auth.users(id) on delete cascade,
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  saved_at timestamptz not null default now()
);

alter table public.diary_backups enable row level security;
revoke all on public.diary_backups from anon, authenticated;
grant select, insert, update on public.diary_backups to authenticated;

create policy "Read own diary backup" on public.diary_backups
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "Create own diary backup" on public.diary_backups
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "Update own diary backup" on public.diary_backups
  for update to authenticated using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
