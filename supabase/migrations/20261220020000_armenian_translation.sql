-- Translations are presentation data, isolated by user and never change ledger rows.
create table public.armenian_translation_cache (
  user_id uuid not null references auth.users(id) on delete cascade,
  original text not null check (char_length(original) between 1 and 500),
  translated text not null check (char_length(translated) between 1 and 2000),
  created_at timestamptz not null default now(),
  primary key (user_id, original)
);
alter table public.armenian_translation_cache enable row level security;
create policy armenian_translation_read on public.armenian_translation_cache
  for select to authenticated using (user_id = auth.uid());
grant select on public.armenian_translation_cache to authenticated;

