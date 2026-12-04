\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('88000000-0000-4000-8000-000000000001','cards@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance,bank_id)
select '88000000-0000-4000-8000-000000000011','88000000-0000-4000-8000-000000000001','Card 1234','card','AMD',100,b.id from public.banks b where b.code='acba_am';
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance,bank_id)
select '88000000-0000-4000-8000-000000000012','88000000-0000-4000-8000-000000000001','Savings','bank','AMD',200,b.id from public.banks b where b.code='acba_am';
select set_config('request.jwt.claims','{"sub":"88000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; event_id uuid; category uuid; event jsonb;
begin
 begin insert into public.accounts(name,account_type,currency) values ('Missing bank','card','AMD'); raise exception 'Card without bank accepted'; exception when check_violation then null; end;
 token:=public.register_notification_device()->>'device_token';
 event:=jsonb_build_object('event_key',repeat('a',64),'source','acba','kind','purchase','amount','10','currency','AMD','merchant','SYNTHETIC SHOP','card_last4','1234','occurred_at',now()::text,'time_source','notification');
 event_id:=(public.ingest_notification_event(token,event)->>'id')::uuid;
 if public.notification_suggested_account(event_id) is distinct from '88000000-0000-4000-8000-000000000011'::uuid then raise exception 'Did not select matching card'; end if;
 select id into category from public.categories where user_id=auth.uid() and kind='expense' limit 1;
 perform public.create_notification_transaction(event_id,'88000000-0000-4000-8000-000000000011',category);
 if (select current_balance::numeric from public.account_balances where id='88000000-0000-4000-8000-000000000011')<>90 then raise exception 'Card balance incorrect'; end if;
 if (select current_balance::numeric from public.account_balances where id='88000000-0000-4000-8000-000000000012')<>200 then raise exception 'Bank balance changed'; end if;
 update public.accounts set account_type='card' where id='88000000-0000-4000-8000-000000000012';
 event_id:=(public.ingest_notification_event(token,event || jsonb_build_object('event_key',repeat('b',64),'card_last4','9876','amount','11'))->>'id')::uuid;
 if public.notification_suggested_account(event_id) is not null then raise exception 'Ambiguous cards should not be guessed'; end if;
end $$;
rollback;
