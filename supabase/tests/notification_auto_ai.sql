\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('af000000-0000-4000-8000-000000000001','notification-ai-a@example.test','authenticated','authenticated'),
 ('af000000-0000-4000-8000-000000000002','notification-ai-b@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"af000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; v_group text;
begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','10','currency','AMD','merchant','SYNTHETICSHOP','card_last4','1111','occurred_at','2026-11-04T08:00:00Z','time_source','notification');
 perform public.ingest_notification_event(token,data);
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('b',64),'occurred_at','2026-11-04T14:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('c',64),'merchant','Private Person'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('d',64),'source','alfa','kind','credit','currency','RUB','card_last4',''));
 if not (select notification_auto_ai from public.profiles where id=auth.uid()) then raise exception 'AI not enabled by default'; end if;
 update public.profiles set notification_auto_ai=false where id=auth.uid();
 if exists(select 1 from public.ai_notification_candidates()) then raise exception 'AI candidates available after disabling'; end if;
 update public.profiles set notification_auto_ai=true where id=auth.uid();
 if (select count(*) from public.ai_notification_candidates())<>2 then raise exception 'Unexpected candidates or failure to group by direction'; end if;
 select group_id into v_group from public.ai_notification_candidates() where merchant='SYNTHETICSHOP' and kind='expense' and item_count=2;
 if v_group is null then raise exception 'Grouped candidate missing'; end if;
 perform set_config('test.notification_ai_group',v_group,true);
 select group_id into v_group from public.ai_notification_candidates() where merchant='SYNTHETICSHOP' and kind='income' and item_count=1;
 if v_group is null then raise exception 'Income group missing'; end if;
 perform set_config('test.notification_ai_income_group',v_group,true);
 perform set_config('request.jwt.claims','{"sub":"af000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
 if exists(select 1 from public.ai_notification_candidates()) then raise exception 'Foreign candidates leaked'; end if;
 perform set_config('request.jwt.claims','{"sub":"af000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
end $$;
reset role;
do $$
declare owner_id constant uuid:='af000000-0000-4000-8000-000000000001'; request_token constant uuid:='af000000-0000-4000-8000-000000000099'; results jsonb;
begin
 if not public.ai_reserve(owner_id,request_token) then raise exception 'Reservation failed'; end if;
 if public.ai_reserve(owner_id,'af000000-0000-4000-8000-000000000098') then raise exception 'Concurrent request accepted'; end if;
 results:=jsonb_build_array(
  jsonb_build_object('groupId',current_setting('test.notification_ai_group'),'category','groceries','confidence',0.99,'unambiguous',true,'reason','clear'),
  jsonb_build_object('groupId',current_setting('test.notification_ai_income_group'),'category','unknown','confidence',0.1,'unambiguous',false,'reason','unknown'));
 perform public.ai_store_notification_results(owner_id,request_token,results,'gemini-3.8-flash');
 if not exists(select 1 from public.ai_merchant_rules where user_id=owner_id and merchant_key='syntheticshop' and enabled) then raise exception 'AI mapping missing'; end if;
 if not exists(select 1 from public.ai_unrecognized_merchants where user_id=owner_id and kind='income' and merchant_key='syntheticshop') then raise exception 'Unknown result not retained'; end if;
 if exists(select 1 from private.notification_ai_candidates(owner_id)) then raise exception 'Saved result sent again'; end if;
 if (select count(*) from public.notification_category_suggestions())<>2 then raise exception 'Mapping did not reach notifications'; end if;
 perform public.ai_release(owner_id,request_token);
end $$;
rollback;
