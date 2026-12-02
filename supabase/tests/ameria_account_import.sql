\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('af000000-0000-4000-8000-000000000001','ameria-account@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select x.id,'af000000-0000-4000-8000-000000000001',x.name,'bank',b.id,'AMD',0 from public.banks b cross join (values
 ('af000000-0000-4000-8000-000000000002'::uuid,'Account'),('af000000-0000-4000-8000-000000000003'::uuid,'Card')) x(id,name) where b.code='ameria_am';
select set_config('request.jwt.claims','{"sub":"af000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $$
<<ameria_account_import>>
declare user_id uuid:='af000000-0000-4000-8000-000000000001'; own_out uuid; income uuid; expense uuid; batch_account uuid; batch_card uuid; result jsonb;
begin
 select id into own_out from public.categories c where c.user_id=ameria_account_import.user_id and c.kind='expense' and c.is_internal_transfer limit 1;
 select id into income from public.categories c where c.user_id=ameria_account_import.user_id and c.kind='income' and c.name='Прочие доходы' limit 1;
 select id into expense from public.categories c where c.user_id=ameria_account_import.user_id and c.kind='expense' and c.name='Прочие расходы' limit 1;
 result:=public.register_statement_import(user_id,'af000000-0000-4000-8000-000000000002','AMD','account.xlsx',repeat('a',64),jsonb_build_array(
 jsonb_build_object('row_number',19,'transaction_date','2026-10-02','transaction_type','expense','amount','80','currency','AMD','account_amount','80','category_id',own_out,'raw_description','Transfer of own funds','raw_data','{}'::jsonb),
 jsonb_build_object('row_number',21,'transaction_date','2026-10-03','transaction_type','expense','amount','2','currency','AMD','account_amount','2','category_id',expense,'raw_description','Commission','raw_data','{}'::jsonb)),'[]'::jsonb,0,'ameria_account_xlsx_v1');
 batch_account:=(result->>'id')::uuid;
 if (result->>'status') <> 'ready' then raise exception 'Account statement was not prepared'; end if;
 if exists(select 1 from public.import_items i where i.batch_id=batch_account and i.categorization_source <> 'manual') then raise exception 'Account row was recategorized'; end if;
 if exists(select 1 from private.ai_candidates(user_id,batch_account)) then raise exception 'Account rows sent to AI'; end if;
 perform public.refresh_statement_categories(batch_account);
 if not exists(select 1 from public.import_items i where i.batch_id=batch_account and i.raw_description='Transfer of own funds' and i.category_id=own_out) then raise exception 'Transfer category did not survive refresh'; end if;
 perform public.confirm_statement_import(batch_account);
 result:=public.register_statement_import(user_id,'af000000-0000-4000-8000-000000000003','AMD','card.xlsx',repeat('b',64),jsonb_build_array(
 jsonb_build_object('row_number',20,'transaction_date','2026-10-02','transaction_type','income','amount','80','currency','AMD','account_amount','80','category_id',income,'raw_description','Transfer of own funds','raw_data','{}'::jsonb)),'[]'::jsonb,0,'ameria_xlsx_v1');
 batch_card:=(result->>'id')::uuid;
 perform public.confirm_statement_import(batch_card);
 if not exists(select 1 from public.transfer_groups g where g.user_id=ameria_account_import.user_id and g.automatic) then raise exception 'Account to card was not linked'; end if;
 if (select count(*) from public.income_expense_transactions t where t.user_id=ameria_account_import.user_id) <> 1 then raise exception 'Transfer or fee counted incorrectly'; end if;
 if not exists(select 1 from public.income_expense_transactions t where t.user_id=ameria_account_import.user_id and t.raw_description='Commission') then raise exception 'Commission excluded from expenses'; end if;
 if public.repeat_statement_import(batch_account) is null then raise exception 'Repeat failed'; end if;
end $$;
rollback;
