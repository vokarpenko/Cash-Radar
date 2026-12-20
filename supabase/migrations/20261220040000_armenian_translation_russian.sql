-- Keep the existing English cache unchanged for already deployed clients.
create table public.armenian_translation_cache_ru (
  user_id uuid not null references auth.users(id) on delete cascade,
  original text not null check (char_length(original) between 1 and 500),
  translated text not null check (char_length(translated) between 1 and 2000),
  created_at timestamptz not null default now(),
  primary key (user_id, original)
);
alter table public.armenian_translation_cache_ru enable row level security;
create policy armenian_translation_ru_read on public.armenian_translation_cache_ru
  for select to authenticated using (user_id = auth.uid());
revoke all on public.armenian_translation_cache_ru from public, anon, authenticated;
grant select on public.armenian_translation_cache_ru to authenticated;
grant all on public.armenian_translation_cache_ru to service_role;
