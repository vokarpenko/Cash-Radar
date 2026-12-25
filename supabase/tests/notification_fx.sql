\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('aa000000-0000-4000-8000-000000000001','acba-card-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'aa000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000001','Synthetic card','card',id,'AMD','1234',1000 from public.banks where code='acba_am';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'aa000000-0000-4000-8000-000000000012','aa000000-0000-4000-8000-000000000001','Synthetic account','bank',id,'AMD',1000 from public.banks where code='acba_am';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
 select 'aa000000-0000-4000-8000-000000000013','aa000000-0000-4000-8000-000000000001','USD card','card',id,'USD','9876',1000
 from public.banks where code='ameria_am';
select set_config('request.jwt.claims','{"sub":"aa000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; estimate jsonb; eid uuid; tx uuid; category uuid;
 card constant uuid:='aa000000-0000-4000-8000-000000000011';
begin
 token:=public.register_notification_device()->>'device_token';
 select id into strict category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','acba','kind','purchase',
   'currency','CNY','amount','478.95','equivalent_currency','AMD','equivalent_amount','26200.36',
   'merchant','Synthetic Shop, CHN','card_last4','1234','occurred_at','2026-11-04T12:30:00Z','time_source','notification');
 eid:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 if public.notification_suggested_account(eid) is distinct from card then raise exception 'AMD card not suggested'; end if;
 if not exists(select from public.notification_event_details where id=eid and equivalent_amount='26200.36' and rate_bank is null)
   then raise exception 'Bank equivalent lost'; end if;
 tx:=public.create_notification_transaction(eid,card,category);
 if not exists(select from public.transactions where id=tx and amount=478.95 and currency='CNY'
    and account_amount=26200.36 and account_currency='AMD') then raise exception 'Wrong currency or debit'; end if;
 if (select current_balance::numeric from public.account_balances where id=card)<>1000-26200.36 then
   raise exception 'Wrong account balance';
 end if;

 estimate:=data||jsonb_build_object('event_key',repeat('b',64),'rate_bank','ameria','rate_value','55.50',
   'rate_at','2026-11-04T12:30:00.000Z','equivalent_amount','26581.73');
 eid:=(public.ingest_notification_event(token,estimate-array['equivalent_amount','equivalent_currency','rate_at','rate_bank','rate_value'])->>'id')::uuid;
 if (public.ingest_notification_event(token,estimate)->>'id')::uuid<>eid then
   raise exception 'Rescan created a duplicate'; end if;
 perform public.ingest_notification_event(token,estimate||'{"rate_value":"55","equivalent_amount":"26342.25"}'::jsonb);
 if not exists(select from public.notification_event_details where id=eid and rate_bank='ameria'
   and rate_value::numeric=55.5 and equivalent_amount='26581.73') then raise exception 'Changed quote on retry'; end if;
 if not exists(select from public.notification_match_candidates(eid) where id=tx and exact_amount)
   then raise exception 'Original currency match lost'; end if;
 begin
   perform public.create_notification_transaction(eid,card,category);
   raise exception 'Duplicate not detected';
 exception when sqlstate 'P0001' then
   if sqlerrm<>'Possible duplicate transaction' then raise; end if;
 end;
 tx:=public.create_notification_transaction(eid,card,category,true);
 if not exists(select from public.transactions where id=tx and account_amount=26581.73 and currency='CNY')
   then raise exception 'Estimate not applied'; end if;

 begin
   perform public.ingest_notification_event(token,estimate||'{"equivalent_amount":"478.95"}'::jsonb);
   raise exception 'Inconsistent quote accepted';
 exception when invalid_parameter_value then null; end;
 begin
   perform public.ingest_notification_event(token,data-'equivalent_amount');
   raise exception 'Partial amount accepted';
 exception when invalid_parameter_value then null; end;
 begin
   perform public.ingest_notification_event(token,data||'{"raw":"unsafe"}'::jsonb);
   raise exception 'Raw payload accepted';
 exception when invalid_parameter_value then null; end;

 -- A USD card remains eligible when AMD is only an estimate.
 eid:=(public.ingest_notification_event(token,estimate||jsonb_build_object('event_key',repeat('c',64),
   'source','ameria','time_source','bank','amount','10','currency','USD','card_last4','9876',
   'rate_value','360','equivalent_amount','3600.00'))->>'id')::uuid;
 tx:=public.create_notification_transaction(eid,'aa000000-0000-4000-8000-000000000013',category);
 if not exists(select from public.transactions where id=tx and account_amount=10 and account_currency='USD') then
   raise exception 'USD card incorrectly converted'; end if;
end $$;
rollback;
