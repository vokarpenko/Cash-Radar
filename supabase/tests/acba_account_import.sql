\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('ab000000-0000-4000-8000-000000000001','acba-account@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select x.id,'ab000000-0000-4000-8000-000000000001',x.name,x.type,b.id,'AMD',1000 from public.banks b cross join (values
 ('ab000000-0000-4000-8000-000000000002'::uuid,'Account','bank'),('ab000000-0000-4000-8000-000000000003'::uuid,'Card','card')) x(id,name,type) where b.code='acba_am';
select set_config('request.jwt.claims','{"sub":"ab000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $$
declare u uuid:='ab000000-0000-4000-8000-000000000001'; income uuid; expense uuid; batch uuid; result jsonb; rows jsonb;
begin
 select id into income from public.categories where user_id=u and kind='income' and name='Прочие доходы' limit 1;
 select id into expense from public.categories where user_id=u and kind='expense' and name='Прочие расходы' limit 1;
 rows:=jsonb_build_array(jsonb_build_object('row_number',22,'transaction_date','2026-10-01','transaction_type','income','amount','100','currency','AMD','account_amount','100','category_id',income,'raw_description','Synthetic income','raw_data','{}'::jsonb),jsonb_build_object('row_number',23,'transaction_date','2026-10-02','transaction_type','expense','amount','50','currency','AMD','account_amount','50','category_id',expense,'raw_description','Synthetic expense','raw_data','{}'::jsonb));
 begin
  perform public.register_statement_import(u,'ab000000-0000-4000-8000-000000000003','AMD','account.xlsx',repeat('b',64),rows,'[]'::jsonb,0,'acba_account_xlsx_v1');
  raise exception 'Account statement accepted on card';
 exception when invalid_parameter_value then null; end;
 result:=public.register_statement_import(u,'ab000000-0000-4000-8000-000000000002','AMD','account.xlsx',repeat('a',64),rows,'[]'::jsonb,0,'acba_account_xlsx_v1');
 batch:=(result->>'id')::uuid;
 if result->>'status'<>'ready' then raise exception 'Account import not ready'; end if;
 if exists(select 1 from public.import_items where batch_id=batch and categorization_source<>'manual') then raise exception 'Account entries automatically categorized'; end if;
 if exists(select 1 from private.ai_candidates(u,batch)) then raise exception 'Account entries available to AI'; end if;
 perform public.confirm_statement_import(batch);
 if (select current_balance::numeric from public.account_balances where id='ab000000-0000-4000-8000-000000000002')<>1050 then raise exception 'Incorrect account balance'; end if;
end $$;
rollback;
