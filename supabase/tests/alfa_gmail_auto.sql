\set ON_ERROR_STOP on
begin;
insert into auth.users (id,email,aud,role) values
 ('80000000-0000-4000-8000-000000000011','auto-alfa@example.test','authenticated','authenticated');
insert into public.accounts (id,user_id,name,account_type,currency,initial_balance,bank_id) values
 ('81000000-0000-4000-8000-000000000011','80000000-0000-4000-8000-000000000011','Alfa','bank','RUB',0,(select id from public.banks where code='alfa_ru'));
select set_config('test.auto.items',jsonb_build_array(jsonb_build_object(
 'row_number',21,'transaction_date','2026-11-01','transaction_type','expense','amount','10.25','currency','RUB','account_amount','10.25',
 'category_id',(select id from public.categories where user_id='80000000-0000-4000-8000-000000000011' and name='Прочие расходы'),
 'raw_description','Synthetic shop      ,','raw_data',jsonb_build_object('posting_date','2026-11-02','bank_operation_code','TEST001')))::text,true);
select set_config('test.auto.batch',(public.register_statement_import('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011','RUB','test.xlsx',repeat('a',64),current_setting('test.auto.items')::jsonb,'[]',0,'alfa_xlsx_v1')->>'id'),true);
select public.gmail_claim_attachment('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011','message','part_0','82000000-0000-4000-8000-000000000011');
do $$ declare result text; begin
 if has_function_privilege('authenticated','public.gmail_alfa_check(uuid,uuid,uuid,text,text,uuid,boolean)','execute') then raise exception 'User can call privileged importer'; end if;
 if has_function_privilege('authenticated','public.gmail_alfa_ai_candidates(uuid,uuid)','execute') then raise exception 'User can call privileged candidate lookup'; end if;
 if (select count(*) from public.gmail_alfa_ai_candidates('80000000-0000-4000-8000-000000000011',current_setting('test.auto.batch')::uuid))<>1 then raise exception 'Alfa AI candidate missing'; end if;
 if (select merchant from public.gmail_alfa_ai_candidates('80000000-0000-4000-8000-000000000011',current_setting('test.auto.batch')::uuid))<>'Synthetic shop' then raise exception 'Bank delimiter was not cleaned'; end if;
 if public.normalize_merchant('Synthetic shop     ,')<>public.normalize_merchant('Synthetic shop') then raise exception 'Match key changed'; end if;
 if private.clean_merchant_name('Shop, Yerevan')<>'Shop, Yerevan' then raise exception 'Internal comma removed'; end if;
 insert into public.ai_merchant_rules(user_id,kind,merchant_key,merchant_name,category_id,confidence,model,prompt_version)
 select '80000000-0000-4000-8000-000000000011','expense',public.normalize_merchant('Synthetic shop'),
   'Synthetic shop',id,0.95,'test','test' from public.categories
   where user_id='80000000-0000-4000-8000-000000000011' and kind='expense' and name='Прочие расходы' limit 1;
 if (select source from private.evaluate_category('80000000-0000-4000-8000-000000000011','expense','Synthetic shop      ,',null,null))<>'ai'
 then raise exception 'Clean rule does not match the original bank name'; end if;
 result:=public.gmail_alfa_check('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011',current_setting('test.auto.batch')::uuid,'message','part_0','82000000-0000-4000-8000-000000000012',true);
 if result<>'lease_expired' then raise exception 'Invalid lease accepted'; end if;
 result:=public.gmail_alfa_check('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011',current_setting('test.auto.batch')::uuid,'message','part_0','82000000-0000-4000-8000-000000000011',true);
 if result<>'completed' then raise exception 'Auto confirmation failed: %',result; end if;
 result:=public.gmail_alfa_check('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011',current_setting('test.auto.batch')::uuid,'message','part_0','82000000-0000-4000-8000-000000000011',true);
 if result<>'completed' or (select count(*) from public.transactions where import_batch_id=current_setting('test.auto.batch')::uuid)<>1 then raise exception 'Retry duplicated transaction'; end if;
end $$;
select set_config('test.auto.batch2',(public.register_statement_import('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011','RUB','second.xlsx',repeat('b',64),current_setting('test.auto.items')::jsonb,'[]',0,'alfa_xlsx_v1')->>'id'),true);
do $$ begin
 if public.gmail_alfa_check('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011',current_setting('test.auto.batch2')::uuid,'message','part_0','82000000-0000-4000-8000-000000000011',true)<>'completed' then raise exception 'Exact bank operation not skipped'; end if;
 if (select imported_count from public.import_batches where id=current_setting('test.auto.batch2')::uuid)<>0 then raise exception 'Exact duplicate imported'; end if;
end $$;
select set_config('test.auto.items2',jsonb_set(current_setting('test.auto.items')::jsonb,'{0,raw_data,bank_operation_code}','"TEST002"')::text,true);
select set_config('test.auto.batch3',(public.register_statement_import('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011','RUB','third.xlsx',repeat('c',64),current_setting('test.auto.items2')::jsonb,'[]',0,'alfa_xlsx_v1')->>'id'),true);
do $$ begin
 if public.gmail_alfa_check('80000000-0000-4000-8000-000000000011','81000000-0000-4000-8000-000000000011',current_setting('test.auto.batch3')::uuid,'message','part_0','82000000-0000-4000-8000-000000000011',true)<>'review_duplicates' then raise exception 'Ambiguous duplicate accepted'; end if;
end $$;
rollback;
