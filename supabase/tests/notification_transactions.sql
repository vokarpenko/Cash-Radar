\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('ad000000-0000-4000-8000-000000000001','notification-create-a@example.test','authenticated','authenticated'),
 ('ad000000-0000-4000-8000-000000000002','notification-create-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance,is_active) values
 ('ad000000-0000-4000-8000-000000000011','ad000000-0000-4000-8000-000000000001','AMD','cash','AMD',1000,true),
 ('ad000000-0000-4000-8000-000000000012','ad000000-0000-4000-8000-000000000001','RUB','cash','RUB',0,true),
 ('ad000000-0000-4000-8000-000000000013','ad000000-0000-4000-8000-000000000001','Archived','cash','AMD',0,false),
 ('ad000000-0000-4000-8000-000000000014','ad000000-0000-4000-8000-000000000002','Foreign','cash','AMD',0,true);
select set_config('request.jwt.claims','{"sub":"ad000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; first_event uuid; second_event uuid; third_event uuid; credit_event uuid; tx uuid; expense uuid; income uuid; version timestamptz;
begin
 token:=public.register_notification_device()->>'device_token';
 select id into expense from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы' limit 1;
 select id into income from public.categories where user_id=auth.uid() and kind='income' and name='Прочие доходы' limit 1;
 data:=jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','100','currency','AMD','merchant','Synthetic Shop','card_last4','1111','occurred_at','2026-11-04T08:00:00Z','time_source','notification');
 -- Keep the three purchases distinct, and make the 09:00 retry match only 08:00.
 first_event:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 second_event:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('b',64),'occurred_at','2026-11-04T13:00:00Z'))->>'id')::uuid;
 third_event:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('c',64),'occurred_at','2026-11-04T18:00:00Z'))->>'id')::uuid;
 if public.notification_suggested_account(second_event) is not null then raise exception 'Unknown wallet card was guessed'; end if;
 credit_event:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('d',64),'source','alfa','kind','credit','currency','RUB','card_last4','','amount','200'))->>'id')::uuid;
 begin perform public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000012',expense); raise exception 'Wrong currency accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000013',expense); raise exception 'Archived account accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000014',expense); raise exception 'Foreign account accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000011',income); raise exception 'Wrong category accepted'; exception when invalid_parameter_value then null; end;
 tx:=public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000011',expense);
 if (public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('e',64),'occurred_at','2026-11-04T09:00:00Z'))->>'id')::uuid <> first_event then raise exception 'Duplicate of linked event reappeared'; end if;
 if public.notification_suggested_account(second_event) is distinct from 'ad000000-0000-4000-8000-000000000011'::uuid then raise exception 'Previously selected card account not suggested'; end if;
 perform set_config('test.notification_create_tx',tx::text,true);
 if not exists(select 1 from public.transaction_details where id=tx and source='notification' and amount::numeric=100 and raw_description='Synthetic Shop') then raise exception 'Transaction fields are incorrect'; end if;
 if (select current_balance::numeric from public.account_balances where id='ad000000-0000-4000-8000-000000000011')<>900 then raise exception 'Expense did not update balance'; end if;
 if not exists(select 1 from public.income_expense_transactions where id=tx) then raise exception 'Expense missing from analytics'; end if;
 begin perform public.create_notification_transaction(first_event,'ad000000-0000-4000-8000-000000000011',expense); raise exception 'One notification created twice'; exception when invalid_parameter_value then null; end;
 begin perform public.create_notification_transaction(second_event,'ad000000-0000-4000-8000-000000000011',expense); raise exception 'Possible duplicate not flagged'; exception when raise_exception then if sqlerrm='Possible duplicate not flagged' then raise; end if; end;
 select updated_at into version from public.notification_match_candidates(second_event) where id=tx;
 if version is null then raise exception 'Existing operation missing from candidates'; end if;
 perform public.set_notification_match(second_event,tx,version);
 if (select count(*) from public.notification_event_details where matched_transaction_id=tx)<>2 then raise exception 'Second notification not linked'; end if;
 perform public.create_notification_transaction(third_event,'ad000000-0000-4000-8000-000000000011',expense,true);
 perform public.create_notification_transaction(credit_event,'ad000000-0000-4000-8000-000000000012',income);
 if (select current_balance::numeric from public.account_balances where id='ad000000-0000-4000-8000-000000000012')<>200 then raise exception 'Income did not update balance'; end if;
 perform set_config('test.notification_create_event',first_event::text,true);
end $$;
reset role;
do $$
declare owner_id constant uuid := 'ad000000-0000-4000-8000-000000000001'; expense uuid; batch uuid; result jsonb;
begin
 select id into expense from public.categories c where c.user_id=owner_id and c.kind='expense' and c.name='Прочие расходы' limit 1;
 result:=public.register_statement_import(owner_id,'ad000000-0000-4000-8000-000000000011','AMD','test.csv',repeat('a',64),jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-04','transaction_type','expense','amount','100','currency','AMD','account_amount','100','category_id',expense,'raw_description','Different statement description','raw_data','{}'::jsonb)),'[]'::jsonb,0,'cashradar_csv_v1');
 batch:=(result->>'id')::uuid;
 if not exists(select 1 from public.import_duplicate_candidates where batch_id=batch and candidate_id=current_setting('test.notification_create_tx')::uuid and source='notification') then raise exception 'Statement did not flag notification operation'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"ad000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 begin perform public.create_notification_transaction(current_setting('test.notification_create_event')::uuid,'ad000000-0000-4000-8000-000000000014',null); raise exception 'Foreign event accepted'; exception when insufficient_privilege then null; end;
end $$;
rollback;
