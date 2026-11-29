\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('9c000000-0000-4000-8000-000000000001','refresh-a@example.test','authenticated','authenticated'),
 ('9c000000-0000-4000-8000-000000000002','refresh-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '9d000000-0000-4000-8000-000000000001','9c000000-0000-4000-8000-000000000001','ACBA','bank',id,'AMD',0 from public.banks where code='acba_am';
select set_config('test.default',(select id::text from public.categories where user_id='9c000000-0000-4000-8000-000000000001' and kind='expense' and name='Прочие расходы'),true),
 set_config('test.food',(select id::text from public.categories where user_id='9c000000-0000-4000-8000-000000000001' and kind='expense' and name='Продукты'),true);
select set_config('test.batch',(public.register_statement_import('9c000000-0000-4000-8000-000000000001','9d000000-0000-4000-8000-000000000001','AMD','synthetic.xlsx',repeat('a',64),
 jsonb_build_array(jsonb_build_object('row_number',26,'transaction_date','2026-11-01','transaction_type','expense','amount','10','currency','AMD','account_amount','10','category_id',current_setting('test.default'),'raw_description','Synthetic shop','raw_data',jsonb_build_object('AD','Synthetic shop'))),'[]',0,'acba_xlsx_v1')->>'id'),true);
select set_config('request.jwt.claims','{"sub":"9c000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
insert into public.category_rules(kind,match_type,pattern,category_id) values('expense','merchant_contains','Synthetic shop',current_setting('test.food')::uuid);
do $$ declare result jsonb; begin
 result:=public.confirm_statement_import(current_setting('test.batch')::uuid);
 if not coalesce((result->>'review_required')::boolean,false) then raise exception 'Confirmation did not request review after rule change'; end if;
 if exists(select 1 from public.transactions where import_batch_id=current_setting('test.batch')::uuid) then raise exception 'Changed categories were silently confirmed'; end if;
 if not exists(select 1 from public.import_item_details where batch_id=current_setting('test.batch')::uuid and category_name='Продукты') then raise exception 'Preview did not update'; end if;
 if public.refresh_statement_categories(current_setting('test.batch')::uuid)<>0 then raise exception 'Repeated refresh changed rows'; end if;
 delete from public.category_rules where pattern='Synthetic shop';
 if public.refresh_statement_categories(current_setting('test.batch')::uuid)<>1 then raise exception 'Disabled rule not refreshed'; end if;
 if not exists(select 1 from public.import_item_details where batch_id=current_setting('test.batch')::uuid and category_name='Прочие расходы') then raise exception 'Stale category retained'; end if;
 result:=public.confirm_statement_import(current_setting('test.batch')::uuid);
 if (result->>'imported_count')::int<>1 then raise exception 'Import was not confirmed'; end if;
 if public.refresh_statement_categories(current_setting('test.batch')::uuid)<>0 then raise exception 'Completed import changed'; end if;
end $$;
reset role;
select set_config('test.manual',(public.register_statement_import('9c000000-0000-4000-8000-000000000001','9d000000-0000-4000-8000-000000000001','AMD','manual.xlsx',repeat('b',64),
 jsonb_build_array(jsonb_build_object('row_number',26,'transaction_date','2026-11-01','transaction_type','expense','amount','10','currency','AMD','account_amount','10','category_id',current_setting('test.default'),'raw_description','Manual synthetic','raw_data',jsonb_build_object('AD','Manual synthetic'))),'[]',0,'acba_xlsx_v1')->>'id'),true);
update public.import_items set category_id=current_setting('test.food')::uuid,categorization_source='manual' where batch_id=current_setting('test.manual')::uuid;
set local role authenticated;
do $$ begin
 if public.refresh_statement_categories(current_setting('test.manual')::uuid)<>0 then raise exception 'Manual category was overwritten'; end if;
 if not exists(select 1 from public.import_item_details where batch_id=current_setting('test.manual')::uuid and category_name='Продукты') then raise exception 'Manual category lost'; end if;
end $$;
reset role;
select set_config('test.csv',(public.register_statement_import('9c000000-0000-4000-8000-000000000001','9d000000-0000-4000-8000-000000000001','AMD','synthetic.csv',repeat('c',64),
 jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-01','transaction_type','expense','amount','10','currency','AMD','account_amount','10','category_id',current_setting('test.food'),'raw_description','Manual CSV','raw_data','{}'::jsonb)),'[]',0,'cashradar_csv_v1')->>'id'),true);
set local role authenticated;
do $$ begin
 if public.refresh_statement_categories(current_setting('test.csv')::uuid)<>0 then raise exception 'CSV categories were recalculated'; end if;
 if not exists(select 1 from public.import_item_details where batch_id=current_setting('test.csv')::uuid and category_name='Продукты') then raise exception 'CSV category changed'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"9c000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
 begin perform public.refresh_statement_categories(current_setting('test.batch')::uuid); raise exception 'Foreign import refreshed'; exception when insufficient_privilege then null; end;
 begin perform public.confirm_statement_import_unchecked(current_setting('test.batch')::uuid); raise exception 'Unchecked import callable'; exception when insufficient_privilege then null; end;
end $$;
rollback;
