\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('84000000-0000-4000-8000-000000000001','alfa-pdf-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '84000000-0000-4000-8000-000000000002','84000000-0000-4000-8000-000000000001','Synthetic Alfa','bank',id,'RUB',100 from public.banks where code='alfa_ru';
do $$
declare result jsonb; category uuid; batch uuid;
begin
 select id into category from public.categories where user_id='84000000-0000-4000-8000-000000000001' and kind='income' and name='Прочие доходы' limit 1;
 result:=public.register_statement_import('84000000-0000-4000-8000-000000000001','84000000-0000-4000-8000-000000000002','RUB','synthetic.pdf',repeat('a',64),jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-20','transaction_type','income','amount','20','currency','RUB','account_amount','20','category_id',category,'raw_description','Synthetic transfer','raw_data',jsonb_build_object('posting_date','2026-11-20','bank_operation_code','TEST123'))),'[]'::jsonb,0,'alfa_pdf_v1');
 if result->>'status'<>'ready' then raise exception 'Import not prepared'; end if;
 batch:=(result->>'id')::uuid;
 if not exists(select 1 from public.import_batches where id=batch and format='alfa_pdf_v1' and object_path like '%.pdf') then raise exception 'Bad file format'; end if;
 if not exists(select 1 from public.import_items where batch_id=batch and original_amount_known=false) then raise exception 'Original amount marked known'; end if;
 perform set_config('request.jwt.claims','{"sub":"84000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
 result:=public.confirm_statement_import(batch);
 if (result->>'imported_count')::integer<>1 then raise exception 'Import not confirmed'; end if;
 if (select current_balance::numeric from public.account_balances where id='84000000-0000-4000-8000-000000000002')<>120 then raise exception 'Incorrect Alfa balance'; end if;
end $$;
rollback;
