\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('84700000-0000-4000-8000-000000000001','acba-cash@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"84700000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select set_config('test.acba.token',public.register_notification_device()->>'device_token',true);
reset role;
do $$
declare p jsonb := jsonb_build_object('event_key',repeat('a',64),'source','acba','kind','cash_withdrawal','amount','300000.00','currency','AMD','merchant','Synthetic ATM, ARM','card_last4','1234','occurred_at',now()::text,'time_source','notification');
begin
 perform public.ingest_notification_event(current_setting('test.acba.token'),p);
 if not exists(select 1 from public.notification_events where kind='cash_withdrawal' and amount=300000) then raise exception 'Withdrawal missing'; end if;
 if not (public.ingest_notification_event(current_setting('test.acba.token'),p)->>'duplicate')::boolean then raise exception 'Withdrawal retry duplicated'; end if;
 begin
   perform public.ingest_notification_event(current_setting('test.acba.token'),p || jsonb_build_object('event_key',repeat('b',64),'kind','cash_withdrawal_reversal'));
   raise exception 'Reversal accepted';
 exception when invalid_parameter_value then null; end;
 perform public.ingest_notification_event(current_setting('test.acba.token'),p || jsonb_build_object('event_key',repeat('c',64),'kind','pre_purchase','time_source','bank','merchant','Synthetic delivery'));
 if not exists(select 1 from public.notification_events where kind='pre_purchase') then raise exception 'Hold missing'; end if;
end $$;
rollback;
