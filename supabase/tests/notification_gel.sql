\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('cf310000-0000-4000-8000-000000000001','gel-card@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'cf310000-0000-4000-8000-000000000011','cf310000-0000-4000-8000-000000000001',
       'GEL test','card',id,'AMD','1234',10000 from public.banks where code='acba_am';
select set_config('request.jwt.claims','{"sub":"cf310000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare
  card constant uuid:='cf310000-0000-4000-8000-000000000011';
  token text; payload jsonb; bank_amount jsonb; estimate jsonb; eid uuid; tx uuid; category uuid;
begin
  token:=public.register_notification_device()->>'device_token';
  select id into strict category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы';
  payload:=jsonb_build_object('event_key',repeat('1',64),'source','acba','kind','purchase',
    'currency','GEL','amount','30.78','merchant','Покупка в GEL','card_last4','1234',
    'occurred_at','2026-11-04T11:13:07Z','time_source','notification');
  bank_amount:='{"equivalent_currency":"AMD","equivalent_amount":"4415.70"}';
  estimate:='{"equivalent_currency":"AMD","equivalent_amount":"4480.03","rate_bank":"acba","rate_value":"145.55","rate_at":"2026-11-04T11:13:07.000Z"}';
  eid:=(public.ingest_notification_event(token,payload||bank_amount)->>'id')::uuid;
  perform public.ingest_notification_event(token,payload||estimate);
  if public.notification_suggested_account(eid) is distinct from card
    or not exists(select from public.notification_event_details where id=eid and equivalent_amount='4415.70' and rate_bank is null)
    then raise exception 'Rate replaced bank amount or wrong account'; end if;
  tx:=public.create_notification_transaction(eid,card,category);
  if not exists(select from public.transactions where id=tx and amount=30.78 and currency='GEL'
      and account_amount=4415.70 and account_currency='AMD' and raw_description='Покупка в GEL')
    or (select current_balance::numeric from public.account_balances where id=card)<>5584.30
    then raise exception 'GEL posting differs from bank amount'; end if;

  payload:=payload||jsonb_build_object('event_key',repeat('2',64),'kind','pre_purchase','time_source','notification','card_last4','');
  eid:=(public.ingest_notification_event(token,payload)->>'id')::uuid;
  if public.notification_suggested_account(eid) is not null then raise exception 'Missing quote treated as AMD'; end if;
  begin
    perform public.ingest_notification_event(token,payload||estimate||'{"rate_bank":"ameria"}'::jsonb);
    raise exception 'Accepted rate from a different bank';
  exception when invalid_parameter_value then null; end;
  perform public.ingest_notification_event(token,payload||estimate);
  if not exists(select from public.notification_event_details where id=eid and equivalent_amount='4480.03' and rate_bank='acba')
    then raise exception 'ACBA estimate not saved on rescan'; end if;
  perform public.ingest_notification_event(token,payload||bank_amount);
  if not exists(select from public.notification_event_details where id=eid and equivalent_amount='4415.70' and rate_bank is null)
    then raise exception 'Rescanned bank amount did not replace estimate'; end if;

  payload:=payload||jsonb_build_object('event_key',repeat('3',64),'source','ameria','kind','purchase');
  eid:=(public.ingest_notification_event(token,payload||estimate||
    '{"rate_bank":"ameria","rate_value":"143.50","equivalent_amount":"4416.93"}'::jsonb)->>'id')::uuid;
  if not exists(select from public.notification_event_details where id=eid and rate_bank='ameria' and equivalent_amount='4416.93')
    then raise exception 'Missing Ameria quote'; end if;
  perform public.ingest_notification_event(token,payload||estimate||jsonb_build_object(
    'event_key',repeat('4',64),'source','acba','kind','cash_withdrawal','time_source','notification'));
  begin
    perform public.ingest_notification_event(token,payload||jsonb_build_object(
      'event_key',repeat('5',64),'source','wallet','time_source','notification'));
    raise exception 'Unrelated wallet format accepted';
  exception when invalid_parameter_value then null; end;
end $$;
rollback;
