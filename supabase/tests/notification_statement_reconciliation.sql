\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('e1000000-0000-4000-8000-000000000001','reconcile@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select 'e1000000-0000-4000-8000-000000000002','e1000000-0000-4000-8000-000000000001','Card','card',id,'AMD','1234',1000 from public.banks where code='acba_am';
select set_config('request.jwt.claims','{"sub":"e1000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare token text; data jsonb; event_id uuid; tx uuid; category uuid;
begin
 token:=public.register_notification_device()->>'device_token';
 select id into category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы' limit 1;
 perform set_config('test.recon_category',category::text,true);
 data:=jsonb_build_object('event_key',repeat('1',64),'source','wallet','kind','purchase','amount','20','currency','AMD','merchant','Synthetic Store','card_last4','1234','occurred_at','2026-11-01T10:00:00Z','time_source','notification');
 event_id:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 tx:=public.create_notification_transaction(event_id,'e1000000-0000-4000-8000-000000000002',category);
 perform set_config('test.recon_tx',tx::text,true);
 event_id:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('2',64),'amount','21','occurred_at','2026-11-02T10:00:00Z'))->>'id')::uuid;
 perform set_config('test.recon_pending',event_id::text,true);
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('3',64),'amount','30','occurred_at','2026-11-03T10:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('4',64),'amount','30','occurred_at','2026-11-03T11:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('5',64),'amount','40','occurred_at','2026-11-04T10:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('6',64),'amount','50','occurred_at','2026-11-06T10:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('7',64),'source','acba','amount','60','occurred_at','2026-11-07T10:00:00Z'));
 perform public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('8',64),'amount','70','occurred_at','2026-11-08T10:00:00Z'));
end $$;
reset role;
select set_config('test.recon_batch',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002','AMD','synthetic.csv',repeat('1',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-01','transaction_type','expense','amount','20','currency','AMD','account_amount','20','category_id',current_setting('test.recon_category'),'raw_description','Different bank name','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',3,'transaction_date','2026-11-02','transaction_type','expense','amount','21','currency','AMD','account_amount','21','category_id',current_setting('test.recon_category'),'raw_description','Other bank description','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ declare result jsonb; linked uuid; begin
 if (select count(*) from public.import_automatic_notification_matches where batch_id=current_setting('test.recon_batch')::uuid)<>2 then raise exception 'Expected two unique matches'; end if;
 result:=public.confirm_statement_import(current_setting('test.recon_batch')::uuid);
 if (result->>'notification_matched_count')::integer<>2 then raise exception 'Matches not reconciled'; end if;
 if (select count(distinct m.candidate_type)
     from public.statement_import_matches(current_setting('test.recon_batch')::uuid) m
     join public.import_item_details i on i.id=m.item_id
     where m.description='Synthetic Store' and (
       (i.row_number=2 and m.candidate_type='transaction' and i.duplicate_decision='skip')
       or (i.row_number=3 and m.candidate_type='notification' and i.duplicate_decision='keep')
     ))<>2 then raise exception 'Confirmed matches missing from statement history'; end if;
 if (select count(*) from public.transactions where user_id=auth.uid())<>2 then raise exception 'Duplicate created or pending row lost'; end if;
 if not exists(select 1 from public.transactions where id=current_setting('test.recon_tx')::uuid and source='statement' and category_id=current_setting('test.recon_category')::uuid) then raise exception 'Original transaction changed'; end if;
 select matched_transaction_id into linked from public.notification_events where id=current_setting('test.recon_pending')::uuid;
 if not exists(select 1 from public.transactions where id=linked and source='statement' and amount=21) then raise exception 'Pending event not linked'; end if;
 if (select current_balance::numeric from public.account_balances where id='e1000000-0000-4000-8000-000000000002')<>959 then raise exception 'Wrong balance'; end if;
end $$;
reset role;
select set_config('test.recon_ambiguous',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002','AMD','ambiguous.csv',repeat('2',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-03','transaction_type','expense','amount','30','currency','AMD','account_amount','30','category_id',current_setting('test.recon_category'),'raw_description','Two notifications','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',3,'transaction_date','2026-11-05','transaction_type','expense','amount','40','currency','AMD','account_amount','40','category_id',current_setting('test.recon_category'),'raw_description','Wrong day','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',4,'transaction_date','2026-11-06','transaction_type','expense','amount','50','currency','AMD','account_amount','50','category_id',current_setting('test.recon_category'),'raw_description','First row','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',5,'transaction_date','2026-11-06','transaction_type','expense','amount','50','currency','AMD','account_amount','50','category_id',current_setting('test.recon_category'),'raw_description','Second row','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',6,'transaction_date','2026-11-07','transaction_type','expense','amount','60','currency','AMD','account_amount','60','category_id',current_setting('test.recon_category'),'raw_description','Different merchant','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',7,'transaction_date','2026-11-08','transaction_type','expense','amount','1','currency','USD','account_amount','70','category_id',current_setting('test.recon_category'),'raw_description','Synthetic Store','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ begin
 if exists(select 1 from public.import_automatic_notification_matches where batch_id=current_setting('test.recon_ambiguous')::uuid) then raise exception 'Ambiguous auto match'; end if;
 if (select candidate_count from public.import_item_details where batch_id=current_setting('test.recon_ambiguous')::uuid and row_number=2)<>2 then raise exception 'Multiple notifications not presented'; end if;
 if (select candidate_count from public.import_item_details where batch_id=current_setting('test.recon_ambiguous')::uuid and row_number=3)<>0 then raise exception 'Different date matched'; end if;
 if (select count(*) from public.import_item_details where batch_id=current_setting('test.recon_ambiguous')::uuid and row_number in (6,7) and candidate_count=1 and automatic_notification_match is null)<>2 then raise exception 'Different merchant or currency not held for review'; end if;
 begin perform public.confirm_statement_import(current_setting('test.recon_ambiguous')::uuid); raise exception 'Ambiguous import accepted'; exception when invalid_parameter_value then null; end;
end $$;
reset role;
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'e1000000-0000-4000-8000-000000000003','e1000000-0000-4000-8000-000000000001','Bank account','bank',id,'AMD',1000 from public.banks where code='acba_am';
set local role authenticated;
do $$ declare token text; event_id uuid; transfer_id uuid; begin
 token:=public.register_notification_device()->>'device_token';
 event_id:=(public.ingest_notification_event(token,jsonb_build_object('event_key',repeat('9',64),'source','acba','kind','account_debit','amount','90','currency','AMD','merchant','Списание с карты ACBA','card_last4','1234','occurred_at','2026-11-09T10:00:00Z','time_source','notification'))->>'id')::uuid;
 transfer_id:=public.create_notification_transfer(event_id,'e1000000-0000-4000-8000-000000000002','e1000000-0000-4000-8000-000000000003');
 perform set_config('test.recon_transfer',transfer_id::text,true);
end $$;
reset role;
select set_config('test.recon_card_batch',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002','AMD','card.csv',repeat('3',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-09','transaction_type','expense','amount','90','currency','AMD','account_amount','90','category_id',current_setting('test.recon_category'),'raw_description','Списание с карты ACBA','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
select set_config('test.recon_bank_batch',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000003','AMD','bank.csv',repeat('4',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-09','transaction_type','income','amount','90','currency','AMD','account_amount','90','category_id',(select id from public.categories where user_id='e1000000-0000-4000-8000-000000000001' and kind='income' and name='Прочие доходы' limit 1),'raw_description','Списание с карты ACBA','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ declare before_count integer; begin
 select count(*) into before_count from public.transactions where user_id=auth.uid();
 if (select count(*) from public.import_automatic_notification_matches where batch_id in (current_setting('test.recon_card_batch')::uuid,current_setting('test.recon_bank_batch')::uuid))<>2 then raise exception 'Transfer sides not matched'; end if;
 perform public.confirm_statement_import(current_setting('test.recon_card_batch')::uuid);
 perform public.confirm_statement_import(current_setting('test.recon_bank_batch')::uuid);
 if (select count(*) from public.transactions where user_id=auth.uid())<>before_count then raise exception 'Duplicate transfer side created'; end if;
 if not exists(select 1 from public.transfer_groups where id=current_setting('test.recon_transfer')::uuid) then raise exception 'Transfer link lost'; end if;
end $$;
reset role;
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'e1000000-0000-4000-8000-000000000004','e1000000-0000-4000-8000-000000000001','Unconfigured card','card',id,'AMD',1000 from public.banks where code='acba_am';
insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
values('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002',current_setting('test.recon_category')::uuid,'expense','2026-11-07',60,'AMD',60,'AMD','Another unrelated shop','manual','confirmed');
select set_config('test.recon_conflict',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002','AMD','conflict.csv',repeat('5',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-07','transaction_type','expense','amount','60','currency','AMD','account_amount','60','category_id',current_setting('test.recon_category'),'raw_description','Synthetic Store','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
select set_config('test.recon_unknown',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000004','AMD','unknown.csv',repeat('6',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-08','transaction_type','expense','amount','70','currency','AMD','account_amount','70','category_id',current_setting('test.recon_category'),'raw_description','Synthetic Store','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ begin
 if exists(select 1 from public.import_automatic_notification_matches where batch_id in (current_setting('test.recon_conflict')::uuid,current_setting('test.recon_unknown')::uuid)) then raise exception 'Unsafe match became automatic'; end if;
 if (select count(*) from public.import_item_details where batch_id in (current_setting('test.recon_conflict')::uuid,current_setting('test.recon_unknown')::uuid) and candidate_count>0 and automatic_notification_match is null)<>2 then raise exception 'Uncertain matches were not left for review'; end if;
end $$;
reset role;
select set_config('request.jwt.claims','{"sub":"e1000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$ declare token text; data jsonb; first_event uuid; alias_event uuid; category uuid; begin
 token:=public.register_notification_device()->>'device_token';
 data:=jsonb_build_object('event_key',repeat('a',64),'source','acba','kind','purchase','amount','80','currency','AMD','merchant','Synthetic Shop, AM','card_last4','1234','occurred_at','2026-11-10T10:00:00Z','time_source','notification');
 first_event:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 alias_event:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('b',64),'source','wallet','merchant','Synthetic Shop'))->>'id')::uuid;
 if first_event<>alias_event or not public.notification_has_wallet(first_event) then raise exception 'Wallet alias not recognized'; end if;
 select id into category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы' limit 1;
 perform public.create_notification_transaction(first_event,'e1000000-0000-4000-8000-000000000002',category);
 data:=data||jsonb_build_object('event_key',repeat('c',64),'amount','81','occurred_at','2026-11-11T10:00:00Z');
 first_event:=(public.ingest_notification_event(token,data)->>'id')::uuid;
 alias_event:=(public.ingest_notification_event(token,data||jsonb_build_object('event_key',repeat('d',64),'source','wallet','merchant','Synthetic Shop'))->>'id')::uuid;
 if first_event<>alias_event then raise exception 'Pending wallet alias not recognized'; end if;
 perform set_config('test.wallet_paired_pending',first_event::text,true);
end $$;
reset role;
select set_config('test.wallet_paired_batch',(public.register_statement_import('e1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000002','AMD','paired.csv',repeat('7',64),jsonb_build_array(
 jsonb_build_object('row_number',2,'transaction_date','2026-11-10','transaction_type','expense','amount','80','currency','AMD','account_amount','80','category_id',current_setting('test.recon_category'),'raw_description','Different bank shop','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',3,'transaction_date','2026-11-11','transaction_type','expense','amount','81','currency','AMD','account_amount','81','category_id',current_setting('test.recon_category'),'raw_description','Different bank shop','raw_data','{}'::jsonb)
),'[]'::jsonb,0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ declare result jsonb; begin
 if (select count(*) from public.import_automatic_notification_matches where batch_id=current_setting('test.wallet_paired_batch')::uuid)<>2 then raise exception 'Wallet aliases were not matched'; end if;
 result:=public.confirm_statement_import(current_setting('test.wallet_paired_batch')::uuid);
 if (result->>'notification_matched_count')::integer<>2 then raise exception 'Wallet aliases were not reconciled'; end if;
 if (select matched_transaction_id from public.notification_events where id=current_setting('test.wallet_paired_pending')::uuid) is null then raise exception 'Pending Wallet alias was not linked'; end if;
end $$;
reset role;
insert into auth.users(id,email,aud,role) values ('e1000000-0000-4000-8000-000000000005','another-reconcile@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"e1000000-0000-4000-8000-000000000005","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 if public.notification_has_wallet(current_setting('test.wallet_paired_pending')::uuid) then raise exception 'Wallet pairing visible to another user'; end if;
 if exists(select 1 from public.statement_import_matches(current_setting('test.recon_batch')::uuid)) then raise exception 'Another user can read statement matches'; end if;
end $$;
rollback;
