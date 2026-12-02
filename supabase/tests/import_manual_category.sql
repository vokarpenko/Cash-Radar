\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('99000000-0000-4000-8000-000000000001','category-a@example.test','authenticated','authenticated'),
 ('99000000-0000-4000-8000-000000000002','category-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '99100000-0000-4000-8000-000000000001','99000000-0000-4000-8000-000000000001','ACBA','bank',id,'AMD',0 from public.banks where code='acba_am';
select set_config('test.items',jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-01',
 'transaction_type','expense','amount','100','currency','AMD','account_amount','100',
 'category_id',(select id from public.categories where user_id='99000000-0000-4000-8000-000000000001' and kind='expense' and name='Прочие расходы'),
 'raw_description','Test merchant','raw_data',jsonb_build_object('X','Test merchant')))::text,true);
select set_config('test.batch',(public.register_statement_import('99000000-0000-4000-8000-000000000001','99100000-0000-4000-8000-000000000001','AMD','test.xlsx',repeat('e',64),current_setting('test.items')::jsonb,'[]',0,'acba_xlsx_v1')->>'id'),true);
select set_config('test.item',(select id::text from public.import_items where batch_id=current_setting('test.batch')::uuid),true);
select set_config('test.category',(select id::text from public.categories where user_id='99000000-0000-4000-8000-000000000001' and kind='expense' and name<>'Прочие расходы' limit 1),true);
select set_config('test.wrong_category',(select id::text from public.categories where user_id='99000000-0000-4000-8000-000000000001' and kind='income' limit 1),true);
select set_config('request.jwt.claims','{"sub":"99000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 begin perform public.set_import_item_category(current_setting('test.item')::uuid,current_setting('test.wrong_category')::uuid); raise exception 'Wrong category type accepted'; exception when invalid_parameter_value then null; end;
end $$;
select public.set_import_item_category(current_setting('test.item')::uuid,current_setting('test.category')::uuid);
select public.refresh_statement_categories(current_setting('test.batch')::uuid);
do $$ begin
 if not exists(select 1 from public.import_item_details where id=current_setting('test.item')::uuid and category_id=current_setting('test.category')::uuid and categorization_source='manual') then raise exception 'Manual category did not survive refresh'; end if;
end $$;
select public.confirm_statement_import(current_setting('test.batch')::uuid);
do $$ begin
 if not exists(select 1 from public.transaction_details where raw_description='Test merchant' and category_id=current_setting('test.category')::uuid) then raise exception 'Manual category was not imported'; end if;
 begin perform public.set_import_item_category(current_setting('test.item')::uuid,current_setting('test.category')::uuid); raise exception 'Completed import edited'; exception when invalid_parameter_value then null; end;
end $$;
select set_config('request.jwt.claims','{"sub":"99000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
 begin perform public.set_import_item_category(current_setting('test.item')::uuid,current_setting('test.category')::uuid); raise exception 'Another user edited import'; exception when insufficient_privilege then null; end;
end $$;
rollback;
