\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('ae000000-0000-4000-8000-000000000001','notification-category-a@example.test','authenticated','authenticated'),
 ('ae000000-0000-4000-8000-000000000002','notification-category-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance) values
 ('ae000000-0000-4000-8000-000000000011','ae000000-0000-4000-8000-000000000001','Test','cash','AMD',0);
select set_config('request.jwt.claims','{"sub":"ae000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
insert into public.category_rules(kind,match_type,pattern,category_id,priority)
select 'expense','merchant_exact','synthetic shop',id,100 from public.categories
where user_id=auth.uid() and name='Продукты' and kind='expense';
do $$
declare token text; v_event_id uuid; category uuid; data jsonb;
begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','100','currency','AMD','merchant','Synthetic Shop','card_last4','1111','occurred_at','2026-11-04T08:00:00Z','time_source','notification');
 v_event_id:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 select s.category_id into category from public.notification_category_suggestions() s where s.event_id=v_event_id and s.source='rule';
 if category is null then raise exception 'Rule was not suggested'; end if;
 perform set_config('request.jwt.claims','{"sub":"ae000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
 if exists(select 1 from public.notification_category_suggestions() s where s.event_id=v_event_id) then raise exception 'Another user saw a suggestion'; end if;
 perform set_config('request.jwt.claims','{"sub":"ae000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
 update public.category_rules set enabled=false where pattern='synthetic shop';
 if exists(select 1 from public.notification_category_suggestions() s where s.event_id=v_event_id) then raise exception 'Disabled rule suggested'; end if;
 begin
  perform public.create_notification_transaction_suggested(v_event_id,'ae000000-0000-4000-8000-000000000011',category);
  raise exception 'Stale suggestion accepted';
 exception when invalid_parameter_value then null; end;
 perform public.create_notification_transaction(v_event_id,'ae000000-0000-4000-8000-000000000011',category);
end $$;
rollback;
