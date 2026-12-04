\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('ac000000-0000-4000-8000-000000000001','acba-rules@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'ac000000-0000-4000-8000-000000000002','ac000000-0000-4000-8000-000000000001','Account','bank',id,'AMD',1000 from public.banks where code='acba_am';
insert into public.bank_own_transfer_patterns(user_id,bank_id,pattern)
select 'ac000000-0000-4000-8000-000000000001',id,'SYNTHETIC MOBILE TRANSFER' from public.banks where code='acba_am';
insert into public.category_rules(user_id,kind,match_type,pattern,category_id)
select user_id,'income','merchant_contains','SYNTHETIC EXCHANGE RECIPIENT',id from public.categories
where user_id='ac000000-0000-4000-8000-000000000001' and kind='income' and is_internal_transfer limit 1;
select set_config('request.jwt.claims','{"sub":"ac000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $$
declare u uuid:='ac000000-0000-4000-8000-000000000001'; inc uuid; exp uuid; item uuid; batch uuid; result jsonb;
begin
 select id into inc from public.categories where user_id=u and kind='income' and name='Прочие доходы' limit 1;
 select id into exp from public.categories where user_id=u and kind='expense' and name='Прочие расходы' limit 1;
 result:=public.register_statement_import(u,'ac000000-0000-4000-8000-000000000002','AMD','account.xlsx',repeat('c',64),jsonb_build_array(
 jsonb_build_object('row_number',22,'transaction_date','2026-10-01','transaction_type','income','amount','100','currency','AMD','account_amount','100','category_id',inc,'raw_description','SYNTHETIC EXCHANGE RECIPIENT','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',23,'transaction_date','2026-10-02','transaction_type','expense','amount','50','currency','AMD','account_amount','50','category_id',exp,'raw_description','SYNTHETIC MOBILE TRANSFER','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',24,'transaction_date','2026-10-03','transaction_type','income','amount','20','currency','AMD','account_amount','20','category_id',inc,'raw_description','OTHER INCOME','raw_data','{}'::jsonb)),'[]'::jsonb,0,'acba_account_xlsx_v1');
 batch:=(result->>'id')::uuid;
 if (select count(*) from public.import_items i join public.categories c on c.id=i.category_id where i.batch_id=batch and c.is_internal_transfer and i.categorization_source='rule')<>2 then raise exception 'Transfer rules not applied'; end if;
 if not exists(select 1 from public.import_items where batch_id=batch and raw_description='OTHER INCOME' and category_id=inc and categorization_source='fallback') then raise exception 'Unrelated income incorrectly categorized'; end if;
 if exists(select 1 from private.ai_candidates(u,batch)) then raise exception 'Account entries available to AI'; end if;
 select id into item from public.import_items where batch_id=batch and raw_description='SYNTHETIC MOBILE TRANSFER';
 perform public.set_import_item_category(item,exp);
 perform public.refresh_statement_categories(batch);
 if not exists(select 1 from public.import_items where id=item and category_id=exp and categorization_source='manual') then raise exception 'Manual override did not survive refresh'; end if;
end $$;
rollback;
