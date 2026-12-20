-- Preserve existing choices; newly created profiles enable notification AI.
alter table public.profiles alter column notification_auto_ai set default true;
