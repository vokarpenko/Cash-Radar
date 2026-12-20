\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('e2000000-0000-4000-8000-000000000001','translation-a@example.test','authenticated','authenticated'),
 ('e2000000-0000-4000-8000-000000000002','translation-b@example.test','authenticated','authenticated');
insert into public.armenian_translation_cache(user_id,original,translated) values
 ('e2000000-0000-4000-8000-000000000001','Վճարում','Payment');
insert into public.armenian_translation_cache_ru(user_id,original,translated) values
 ('e2000000-0000-4000-8000-000000000001','Վճարում','Оплата'),
 ('e2000000-0000-4000-8000-000000000002','Վճարում','Платёж');
select set_config('request.jwt.claims','{"sub":"e2000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 if (select count(*) from public.armenian_translation_cache_ru) <> 1
   or (select translated from public.armenian_translation_cache_ru where original='Վճարում') <> 'Оплата'
   or (select translated from public.armenian_translation_cache where original='Վճարում') <> 'Payment'
 then raise exception 'Translation cache is not isolated by owner or language'; end if;
 if has_table_privilege('authenticated','public.armenian_translation_cache_ru','insert')
   or has_table_privilege('authenticated','public.armenian_translation_cache_ru','update')
   or has_table_privilege('authenticated','public.armenian_translation_cache_ru','delete')
 then raise exception 'Client can modify translation cache'; end if;
end $$;
rollback;
