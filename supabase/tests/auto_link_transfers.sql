\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('80000000-0000-4000-8000-000000000001','auto-transfer-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select x.id,'80000000-0000-4000-8000-000000000001',x.name,'bank',b.id,'RUB',0 from public.banks b cross join (values
 ('80000000-0000-4000-8000-000000000002'::uuid,'Card'),
 ('80000000-0000-4000-8000-000000000003'::uuid,'Deposit'),
 ('80000000-0000-4000-8000-000000000004'::uuid,'Other')) x(id,name) where b.code='sber_ru';
select set_config('request.jwt.claims','{"sub":"80000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $$
declare e uuid; i uuid; b1 uuid; b2 uuid; g uuid; result jsonb; before_count integer;
begin
 select id into e from public.categories where user_id='80000000-0000-4000-8000-000000000001' and name='Прочие расходы' and kind='expense' limit 1;
 select id into i from public.categories where user_id='80000000-0000-4000-8000-000000000001' and name='Прочие доходы' and kind='income' limit 1;
 result:=public.register_statement_import('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002','RUB','card.pdf',repeat('1',64),jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-20','transaction_type','expense','amount','20','currency','RUB','account_amount','20','category_id',e,'raw_description','Прочие операции SBERBANK ONL@IN KARTA-VKLAD','raw_data','{}'::jsonb)),'[]'::jsonb,0,'sber_pdf_v1'); b1:=(result->>'id')::uuid;
 result:=public.register_statement_import('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000003','RUB','deposit.pdf',repeat('2',64),jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-20','transaction_type','income','amount','20','currency','RUB','account_amount','20','category_id',i,'raw_description','Зачисление','raw_data','{}'::jsonb)),'[]'::jsonb,0,'sber_pdf_v1'); b2:=(result->>'id')::uuid;
 perform public.confirm_statement_import(b1);
 if exists(select 1 from public.transfer_groups where user_id='80000000-0000-4000-8000-000000000001') then raise exception 'Linked without other side'; end if;
 perform public.confirm_statement_import(b2);
 select id into g from public.transfer_groups where user_id='80000000-0000-4000-8000-000000000001' and automatic;
 if g is null then raise exception 'Unique Sber pair was not linked'; end if;
 if exists(select 1 from public.income_expense_transactions where user_id='80000000-0000-4000-8000-000000000001') then raise exception 'Linked pair counted as income or expense'; end if;
 perform public.unlink_transfer(g);
 if public.auto_link_transfers()<>0 then raise exception 'Unlinked pair was recreated'; end if;
 -- Two indistinguishable credits must not be paired automatically.
 select id into e from public.categories where user_id='80000000-0000-4000-8000-000000000001' and is_internal_transfer and kind='expense' limit 1;
 select id into i from public.categories where user_id='80000000-0000-4000-8000-000000000001' and is_internal_transfer and kind='income' limit 1;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description) values
 ('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002',e,'expense','2026-11-21',50,'RUB',50,'RUB','Own transfer'),
 ('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000003',i,'income','2026-11-21',50,'RUB',50,'RUB','Own transfer'),
 ('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000004',i,'income','2026-11-21',50,'RUB',50,'RUB','Own transfer');
 if public.auto_link_transfers()<>0 then raise exception 'Ambiguous pairs linked'; end if;
end $$;
rollback;
