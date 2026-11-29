\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('93000000-0000-4000-8000-000000000001','apply-a@example.test','authenticated','authenticated'),
 ('93000000-0000-4000-8000-000000000002','apply-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance) values
 ('94000000-0000-4000-8000-000000000001','93000000-0000-4000-8000-000000000001','A','cash','AMD',0),
 ('94000000-0000-4000-8000-000000000002','93000000-0000-4000-8000-000000000002','B','cash','AMD',0);
select set_config('test.default',(select id::text from public.categories where user_id='93000000-0000-4000-8000-000000000001' and name='Прочие расходы'),true),
 set_config('test.food',(select id::text from public.categories where user_id='93000000-0000-4000-8000-000000000001' and name='Продукты'),true);
insert into public.transactions(id,user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description) values
 ('95000000-0000-4000-8000-000000000001','93000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001',current_setting('test.default')::uuid,'expense','2026-11-01',10,'AMD',10,'AMD','Pet Shop'),
 ('95000000-0000-4000-8000-000000000002','93000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001',current_setting('test.default')::uuid,'expense','2026-11-02',10,'AMD',10,'AMD','Pet Shop 2'),
 ('95000000-0000-4000-8000-000000000003','93000000-0000-4000-8000-000000000002','94000000-0000-4000-8000-000000000002',(select id from public.categories where user_id='93000000-0000-4000-8000-000000000002' and name='Прочие расходы'),'expense','2026-11-02',10,'AMD',10,'AMD','Pet Shop');
insert into public.transactions(id,user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description) values
 ('95000000-0000-4000-8000-000000000004','93000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001',current_setting('test.default')::uuid,'expense','2026-11-03',10,'AMD',10,'AMD','Pet Shop transfer'),
 ('95000000-0000-4000-8000-000000000005','93000000-0000-4000-8000-000000000001','94000000-0000-4000-8000-000000000001',(select id from public.categories where user_id='93000000-0000-4000-8000-000000000001' and name='Прочие доходы'),'income','2026-11-03',10,'AMD',10,'AMD','Transfer');
insert into public.transfer_groups(user_id,debit_id,credit_id) values
 ('93000000-0000-4000-8000-000000000001','95000000-0000-4000-8000-000000000004','95000000-0000-4000-8000-000000000005');
select set_config('request.jwt.claims','{"sub":"93000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select public.update_transaction_with_rule('95000000-0000-4000-8000-000000000001',jsonb_build_object(
 'account_id','94000000-0000-4000-8000-000000000001','category_id',current_setting('test.food'),'transaction_type','expense',
 'transaction_date','2026-11-01','amount','10','currency','AMD','account_amount','10','account_currency','AMD','raw_description','Pet Shop'), 'Pet Shop','merchant_contains');
select set_config('test.rule',(select id::text from public.category_rules where pattern='Pet Shop'),true);
do $$ begin
 if exists(select 1 from public.category_feedback where merchant_key='pet shop') then raise exception 'Unexpected automatic memory'; end if;
 if public.apply_category_rule(current_setting('test.rule')::uuid,true)<>1 then raise exception 'Incorrect preview'; end if;
 if public.apply_category_rule(current_setting('test.rule')::uuid,false)<>1 then raise exception 'Incorrect applied count'; end if;
 if not exists(select 1 from public.transaction_details where id='95000000-0000-4000-8000-000000000002' and category_id=current_setting('test.food')::uuid and categorization_source='rule') then raise exception 'Rule not applied'; end if;
 if not exists(select 1 from public.transaction_details where id='95000000-0000-4000-8000-000000000004' and category_id=current_setting('test.default')::uuid) then raise exception 'Linked transfer changed'; end if;
 if exists(select 1 from public.category_feedback) then raise exception 'Bulk application created feedback'; end if;
 begin
   perform public.update_transaction_with_rule('95000000-0000-4000-8000-000000000002',jsonb_build_object(
    'account_id','94000000-0000-4000-8000-000000000001','category_id',current_setting('test.default'),'transaction_type','expense',
    'transaction_date','2026-11-02','amount','10','currency','AMD','account_amount','10','account_currency','AMD','raw_description','Pet Shop 2'), 'Pet Shop','merchant_contains');
   raise exception 'Conflicting rule accepted';
 exception when unique_violation then null; end;
 if not exists(select 1 from public.transaction_details where id='95000000-0000-4000-8000-000000000002' and category_id=current_setting('test.food')::uuid) then raise exception 'Conflicting rule changed transaction'; end if;
end $$;
reset role;
select set_config('request.jwt.claims','{"sub":"93000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 begin perform public.apply_category_rule(current_setting('test.rule')::uuid,false); raise exception 'Foreign rule applied';
 exception when insufficient_privilege then null; end;
 if not exists(select 1 from public.transaction_details where id='95000000-0000-4000-8000-000000000003' and category_name='Прочие расходы') then raise exception 'Foreign transaction changed'; end if;
end $$;
rollback;
