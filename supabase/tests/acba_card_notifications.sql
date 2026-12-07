\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('aa000000-0000-4000-8000-000000000001','acba-card-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'aa000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000001','Synthetic card','card',id,'AMD','1234',1000 from public.banks where code='acba_am';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'aa000000-0000-4000-8000-000000000012','aa000000-0000-4000-8000-000000000001','Synthetic account','bank',id,'AMD',1000 from public.banks where code='acba_am';
select set_config('request.jwt.claims','{"sub":"aa000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; debit uuid; credit uuid; c2c uuid; category uuid; tx uuid; transfer_id uuid;
begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','acba','kind','account_debit','amount','100','currency','AMD','merchant','Списание с карты ACBA','card_last4','1234','occurred_at','2026-11-04T12:30:00Z','time_source','notification');
 debit:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 if public.notification_suggested_account(debit) is distinct from 'aa000000-0000-4000-8000-000000000011'::uuid then raise exception 'card not suggested'; end if;
 transfer_id:=public.create_notification_transfer(debit,'aa000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000012');
 if not exists(select 1 from public.transfer_groups where id=transfer_id and debit_id is not null and credit_id is not null) then raise exception 'transfer not linked'; end if;
 begin perform public.create_notification_transfer(debit,'aa000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000012'); raise exception 'duplicate accepted'; exception when invalid_parameter_value then null; end;
 credit:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('b',64),'kind','account_credit','amount','30'))->>'id')::uuid;
 perform public.create_notification_transfer(credit,'aa000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000012');
 if (select current_balance::numeric from public.account_balances where id='aa000000-0000-4000-8000-000000000011')<>930 then raise exception 'wrong card balance'; end if;
 if (select current_balance::numeric from public.account_balances where id='aa000000-0000-4000-8000-000000000012')<>1070 then raise exception 'wrong account balance'; end if;
 c2c:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('c',64),'kind','card_transfer','amount','10'))->>'id')::uuid;
 select id into category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы' limit 1;
 tx:=public.create_notification_transaction(c2c,'aa000000-0000-4000-8000-000000000011',category);
 if not exists(select 1 from public.transactions where id=tx and transaction_type='expense') then raise exception 'C2C was not an expense'; end if;
end $$;
rollback;
