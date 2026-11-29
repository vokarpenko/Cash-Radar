\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('98000000-0000-4000-8000-000000000001','transfer-analytics-a@example.test','authenticated','authenticated'),
 ('98000000-0000-4000-8000-000000000002','transfer-analytics-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance) values
 ('98100000-0000-4000-8000-000000000001','98000000-0000-4000-8000-000000000001','ACBA','cash','AMD',1000),
 ('98100000-0000-4000-8000-000000000002','98000000-0000-4000-8000-000000000001','Alfa','cash','AMD',2000);
select set_config('request.jwt.claims','{"sub":"98000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
insert into public.transactions(account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description)
select '98100000-0000-4000-8000-000000000001',id,'income','2026-11-02',500,'AMD',500,'AMD','Synthetic own transfer'
from public.categories where user_id=(select auth.uid()) and kind='income' and name='Перевод собственных средств';
insert into public.transactions(account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description)
select '98100000-0000-4000-8000-000000000002',id,'expense','2026-11-02',300,'AMD',300,'AMD','Synthetic own transfer'
from public.categories where user_id=(select auth.uid()) and kind='expense' and name='Перевод собственных средств';
insert into public.transactions(account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description)
select '98100000-0000-4000-8000-000000000001',id,'expense','2026-11-02',50,'AMD',50,'AMD','Synthetic purchase'
from public.categories where user_id=(select auth.uid()) and kind='expense' and name='Продукты';
select public.save_budget_version(id,'2026-11-01','AMD',500)
from public.categories where user_id=(select auth.uid()) and kind='expense' and name in ('Продукты','Перевод собственных средств');
do $$ begin
 if (select count(*) from public.categories where user_id=(select auth.uid()) and is_internal_transfer)<>2 then raise exception 'Transfer categories not marked'; end if;
 if (select sum(operation_count) from public.monthly_analytics_activity('2026-11-01'))<>1 then raise exception 'Monthly analytics includes own transfers'; end if;
 if (select sum(operation_count) from public.period_analytics_activity('2026-11-01','2026-11-30'))<>1 then raise exception 'Period analytics includes own transfers'; end if;
 if (select count(*) from public.income_expense_transactions)<>1 then raise exception 'Reporting view includes own transfers'; end if;
 if (select count(*) from public.effective_monthly_budgets('2026-11-01'))<>1 then raise exception 'Internal transfer budget included'; end if;
 if (select current_balance::numeric from public.account_balances where name='ACBA')<>1450 then raise exception 'ACBA balance changed'; end if;
 if (select current_balance::numeric from public.account_balances where name='Alfa')<>1700 then raise exception 'Alfa balance changed'; end if;
end $$;
update public.categories set name='Мои переводы' where name='Перевод собственных средств' and kind='income';
do $$ begin
 if (select sum(operation_count) from public.monthly_analytics_activity('2026-11-01'))<>1 then raise exception 'Renaming changed transfer classification'; end if;
end $$;
update public.transactions set category_id=(select id from public.categories where user_id=(select auth.uid()) and kind='expense' and is_internal_transfer limit 1)
where raw_description='Synthetic purchase';
do $$ begin
 if exists(select 1 from public.monthly_analytics_activity('2026-11-01')) then raise exception 'Existing recategorized operation still counted'; end if;
 if (select current_balance::numeric from public.account_balances where name='ACBA')<>1450 then raise exception 'Recategorization changed balance'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"98000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
 if exists(select 1 from public.monthly_analytics_activity('2026-11-01')) then raise exception 'Other user data visible'; end if;
end $$;
rollback;
