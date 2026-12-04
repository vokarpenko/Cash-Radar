\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('8b000000-0000-4000-8000-000000000001','saved-identifiers@example.test','authenticated','authenticated'),
 ('8b000000-0000-4000-8000-000000000002','saved-identifiers-other@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,bank_id,statement_last4)
select '8b000000-0000-4000-8000-000000000011','8b000000-0000-4000-8000-000000000001','ACBA card','card','AMD',id,'2428' from public.banks where code='acba_am';
insert into public.accounts(id,user_id,name,account_type,currency,bank_id,statement_last4)
select '8b000000-0000-4000-8000-000000000012','8b000000-0000-4000-8000-000000000001','Ameria card','card','AMD',id,'2428' from public.banks where code='ameria_am';
select set_config('request.jwt.claims','{"sub":"8b000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; wallet uuid; bank uuid; wrong uuid;
begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','100','currency','AMD','merchant','Synthetic Shop','card_last4','2428','occurred_at',now()::text,'time_source','notification');
 wallet:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 if public.notification_suggested_account(wallet) is not null then raise exception 'Wallet with same last four in different banks was guessed'; end if;
 bank:=(public.ingest_notification_event(token,data || jsonb_build_object('event_key',repeat('b',64),'source','acba','amount','200'))->>'id')::uuid;
 if public.notification_suggested_account(bank) is distinct from '8b000000-0000-4000-8000-000000000011'::uuid then raise exception 'Explicit ACBA account was not suggested'; end if;
 wrong:=(public.ingest_notification_event(token,data || jsonb_build_object('event_key',repeat('c',64),'source','acba','card_last4','9999','amount','300'))->>'id')::uuid;
 if public.notification_suggested_account(wrong) is not null then raise exception 'Mismatched saved card digits were guessed'; end if;
 if exists(select 1 from public.transactions where user_id=auth.uid()) then raise exception 'Suggestion created transaction'; end if;
end $$;
rollback;
