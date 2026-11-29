-- Mark transfer categories by identity rather than by their editable name.
alter table public.categories add column is_internal_transfer boolean not null default false;
update public.categories set is_internal_transfer=true
 where name='Перевод собственных средств' and kind in ('income','expense');

create function private.mark_default_transfer_category() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.name='Перевод собственных средств' and new.kind in ('income','expense') then
  new.is_internal_transfer:=true;
 end if;
 return new;
end; $$;
create trigger categories_mark_default_transfer before insert on public.categories
 for each row execute function private.mark_default_transfer_category();

-- Balances still use all postings; only income/expense reporting excludes them.
create or replace view public.income_expense_transactions with (security_invoker=true) as
select t.* from public.transactions t
join public.categories c on c.id=t.category_id and c.user_id=t.user_id
where not c.is_internal_transfer and not exists
 (select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id));

-- Per-day, account and original-currency totals; transfer legs are not income or expense.
create or replace function public.period_analytics_activity(p_start date, p_end date)
returns table(account_id uuid, account_name text, account_active boolean, category_id uuid, category_name text, transaction_date date,
 transaction_type text, currency text, account_currency text, operation_count bigint,
 amount text, account_amount text)
language plpgsql stable security invoker set search_path='' as $$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_start is null or p_end is null or p_start > p_end or p_start < date '1900-01-01' or p_end > date '2100-12-31' then
  raise exception 'Invalid period' using errcode='22023';
 end if;
 return query
 select a.id,a.name,a.is_active,c.id,c.name,t.transaction_date,t.transaction_type,t.currency,t.account_currency,
        count(*),sum(t.amount)::text,sum(t.account_amount)::text
 from public.transactions t
 join public.accounts a on a.user_id=t.user_id and a.id=t.account_id
 join public.categories c on c.user_id=t.user_id and c.id=t.category_id
 where t.user_id=(select auth.uid()) and t.status='confirmed' and not c.is_internal_transfer
   and t.transaction_date >= p_start and t.transaction_date <= p_end
   and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in (g.debit_id,g.credit_id))
 group by a.id,a.name,a.is_active,c.id,c.name,t.transaction_date,t.transaction_type,t.currency,t.account_currency
 order by t.transaction_date,a.id,c.id,t.transaction_type,t.currency,t.account_currency;
end $$;
revoke all on function public.period_analytics_activity(date,date) from public,anon,authenticated;
grant execute on function public.period_analytics_activity(date,date) to authenticated;

-- Align per-account conversion rounding between monthly and period analytics.
-- Aggregate exact amounts without exposing individual descriptions to a rate provider.
create or replace function public.monthly_analytics_activity(p_month date)
returns table(category_id uuid, category_name text, transaction_type text, transaction_date date,
 currency text, account_currency text, bank_id uuid, operation_count bigint,
 amount text, account_amount text)
language plpgsql stable security invoker set search_path = '' as $$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_month is null or p_month <> date_trunc('month',p_month)::date or p_month < date '1900-01-01' or p_month >= date '2101-01-01' then
   raise exception 'Invalid month' using errcode='22023';
 end if;
 return query
 select t.category_id,c.name,t.transaction_type,t.transaction_date,t.currency,t.account_currency,a.bank_id,
        count(*),sum(t.amount)::text,sum(t.account_amount)::text
 from public.transactions t
 join public.categories c on c.user_id=t.user_id and c.id=t.category_id
 join public.accounts a on a.user_id=t.user_id and a.id=t.account_id
 where t.user_id=(select auth.uid()) and t.status='confirmed' and not c.is_internal_transfer
   and t.transaction_date >= p_month and t.transaction_date < (p_month + interval '1 month')::date
   and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id))
 group by t.category_id,c.name,t.transaction_type,t.transaction_date,t.currency,t.account_currency,a.bank_id,a.id
 order by c.name,t.category_id,t.transaction_type,t.transaction_date,t.currency,t.account_currency,a.bank_id,a.id;
end $$;
revoke all on function public.monthly_analytics_activity(date) from public,anon,authenticated;
grant execute on function public.monthly_analytics_activity(date) to authenticated;

create or replace function public.effective_monthly_budgets(p_month date)
returns table(category_id uuid, category_name text, currency text, amount text)
language plpgsql stable security invoker set search_path = '' as $$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_month is null or p_month <> date_trunc('month',p_month)::date or p_month < date '1900-01-01' or p_month >= date '2101-01-01' then
   raise exception 'Invalid month' using errcode='22023';
 end if;
 return query
 select b.category_id,c.name,b.currency,b.amount::text
 from (select distinct on (v.category_id) v.category_id,v.currency,v.amount
       from public.budget_versions v where v.user_id=(select auth.uid()) and v.effective_month<=p_month
       order by v.category_id,v.effective_month desc) b
 join public.categories c on c.user_id=(select auth.uid()) and c.id=b.category_id
 where b.amount is not null and not c.is_internal_transfer order by c.name,b.category_id;
end $$;
revoke all on function public.effective_monthly_budgets(date) from public,anon,authenticated;
grant execute on function public.effective_monthly_budgets(date) to authenticated;
