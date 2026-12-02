\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('82000000-0000-4000-8000-000000000001','raif-merchant-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '82000000-0000-4000-8000-000000000002','82000000-0000-4000-8000-000000000001','Test','bank',id,'RUB',0 from public.banks where code='raiffeisen_ru';
do $$ declare expense uuid; income uuid; result jsonb; bid uuid; begin
select id into expense from public.categories where user_id='82000000-0000-4000-8000-000000000001' and name='Прочие расходы' and kind='expense' limit 1;
select id into income from public.categories where user_id='82000000-0000-4000-8000-000000000001' and name='Прочие доходы' and kind='income' limit 1;
result:=public.register_statement_import('82000000-0000-4000-8000-000000000001','82000000-0000-4000-8000-000000000002','RUB','x.csv',repeat('f',64),jsonb_build_array(
jsonb_build_object('row_number',2,'transaction_date','2026-11-20','transaction_type','expense','amount','20','currency','RUB','account_amount','20','category_id',expense,'raw_description','Оплата покупки по карте. CARD **1111 15SEP RUB 20.00 SYNTHETIC SHOP. MOSKVA','raw_data',jsonb_build_object('posting_date','2026-11-20')),
jsonb_build_object('row_number',3,'transaction_date','2026-11-20','transaction_type','income','amount','1','currency','RUB','account_amount','1','category_id',income,'raw_description','Выплата кэшбэка','raw_data',jsonb_build_object('posting_date','2026-11-20'))),'[]'::jsonb,0,'raiffeisen_csv_v1');
bid:=(result->>'id')::uuid;
if not exists(select 1 from private.ai_candidates('82000000-0000-4000-8000-000000000001',bid) where merchant='SYNTHETIC SHOP. MOSKVA') then raise exception 'Merchant missing'; end if;
if exists(select 1 from private.ai_candidates('82000000-0000-4000-8000-000000000001',bid) where merchant ilike '%кэшб%') then raise exception 'Cashback sent to AI'; end if;
if not exists(select 1 from public.import_items where batch_id=bid and raw_description='Выплата кэшбэка' and category_id=income) then raise exception 'Cashback category wrong'; end if;
end $$;
rollback;
