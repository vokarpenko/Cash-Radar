\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('ab000000-0000-4000-8000-000000000001','alfa-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'ab000000-0000-4000-8000-000000000011','ab000000-0000-4000-8000-000000000001','Synthetic card','card',id,'RUB','5599',1000 from public.banks where code='alfa_ru';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'ab000000-0000-4000-8000-000000000012','ab000000-0000-4000-8000-000000000001','Synthetic account','bank',id,'RUB','0203',1000 from public.banks where code='alfa_ru';
select set_config('request.jwt.claims','{"sub":"ab000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; event_id uuid; transfer_id uuid;
begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','alfa','kind','own_accounts','amount','150','currency','RUB','merchant','Перевод между своими счетами','card_last4','5599','target_last4','0203','occurred_at','2026-11-04T12:30:00Z','time_source','notification');
 event_id:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 if public.notification_suggested_account(event_id) is distinct from 'ab000000-0000-4000-8000-000000000011'::uuid then raise exception 'source account not suggested'; end if;
 if public.notification_suggested_target_account(event_id) is distinct from 'ab000000-0000-4000-8000-000000000012'::uuid then raise exception 'target account not suggested'; end if;
 transfer_id:=public.create_notification_transfer(event_id,'ab000000-0000-4000-8000-000000000011','ab000000-0000-4000-8000-000000000012');
 if not exists(select 1 from public.transfer_groups where id=transfer_id and debit_id is not null and credit_id is not null) then raise exception 'transfer not linked'; end if;
 if (select current_balance::numeric from public.account_balances where id='ab000000-0000-4000-8000-000000000011')<>850 then raise exception 'wrong source balance'; end if;
 if (select current_balance::numeric from public.account_balances where id='ab000000-0000-4000-8000-000000000012')<>1150 then raise exception 'wrong target balance'; end if;
 begin perform public.ingest_notification_event(token,data - 'target_last4'); raise exception 'missing target accepted'; exception when invalid_parameter_value then null; end;
 event_id:=(public.ingest_notification_event(token,(data - 'target_last4')||jsonb_build_object('event_key',repeat('b',64),'kind','own_transfer'))->>'id')::uuid;
 if event_id is null then raise exception 'phone transfer was not accepted'; end if;
end $$;
rollback;
