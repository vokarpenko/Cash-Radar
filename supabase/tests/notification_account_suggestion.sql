\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('87000000-0000-4000-8000-000000000001','suggest-a@example.test','authenticated','authenticated'),
 ('87000000-0000-4000-8000-000000000002','suggest-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,bank_id)
select f.id::uuid,'87000000-0000-4000-8000-000000000001',f.name,'bank','AMD',b.id
from (values ('87000000-0000-4000-8000-000000000011','Карта 1234','acba_am'),
 ('87000000-0000-4000-8000-000000000012','Вклад','acba_am'),
 ('87000000-0000-4000-8000-000000000013','Ameria 1234','ameria_am')) f(id,name,code)
join public.banks b on b.code=f.code;
select set_config('request.jwt.claims','{"sub":"87000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; wallet jsonb; bank jsonb; wallet_id uuid; bank_id uuid; expense uuid; account_id uuid := '87000000-0000-4000-8000-000000000011';
begin
 token:=public.register_notification_device()->>'device_token';
 wallet:=jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','10','currency','AMD','merchant','SYNTHETIC SHOP','card_last4','1234','occurred_at',now()::text,'time_source','notification');
 wallet_id:=(public.ingest_notification_event(token,wallet)->>'id')::uuid;
 if public.notification_suggested_account(wallet_id) is not null then raise exception 'Same card suffix across banks must be ambiguous'; end if;
 bank:=wallet || jsonb_build_object('event_key',repeat('b',64),'source','acba','merchant','SYNTHETIC SHOP, ESP');
 bank_id:=(public.ingest_notification_event(token,bank)->>'id')::uuid;
 if bank_id<>wallet_id or public.notification_suggested_account(wallet_id) is distinct from account_id then raise exception 'Paired bank and suffix did not resolve account'; end if;
 select id into expense from public.categories where user_id=auth.uid() and kind='expense' limit 1;
 perform public.create_notification_transaction(wallet_id,account_id,expense);
 wallet_id:=(public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('c',64),'amount','11'))->>'id')::uuid;
 if public.notification_suggested_account(wallet_id) is distinct from account_id then raise exception 'Previous selection was not remembered'; end if;
 perform set_config('test.suggestion.event',wallet_id::text,true);
end $$;
select set_config('request.jwt.claims','{"sub":"87000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
 begin perform public.notification_suggested_account(current_setting('test.suggestion.event')::uuid); raise exception 'Foreign notification was accepted'; exception when insufficient_privilege then null; end;
end $$;
rollback;
