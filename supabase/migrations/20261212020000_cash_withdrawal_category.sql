-- Cash withdrawals are expenses when a separate cash balance is not tracked.
-- Avoid duplicate default categories, including an existing child category.
insert into public.categories(user_id, name, kind)
select u.id, 'Снятие наличных', 'expense' from auth.users u
where not exists (
  select 1 from public.categories c where c.user_id=u.id and c.kind='expense' and not c.is_internal_transfer
    and lower(btrim(c.name))=lower('Снятие наличных')
);

create function private.create_cash_withdrawal_category() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.categories c where c.user_id=new.id
      and c.kind='expense' and not c.is_internal_transfer and lower(btrim(c.name))=lower('Снятие наличных')) then
    insert into public.categories(user_id,name,kind) values(new.id,'Снятие наличных','expense');
  end if;
  return new;
end;
$$;
revoke all on function private.create_cash_withdrawal_category() from public, anon, authenticated;
create trigger zz_create_cash_withdrawal_category after insert on auth.users
  for each row execute function private.create_cash_withdrawal_category();

-- ACBA's observed statement uses an Armenian transaction type. Ameria's
-- supplied app example has an ATM number; its XLSX wording needs validation.
create function private.is_cash_withdrawal(bank_code text, description text) returns boolean
language sql immutable set search_path = '' as $$
 select coalesce(case bank_code
     when 'acba_am' then description ~* '^\s*Կանխիկացում([[:space:]·]|$)'
     when 'ameria_am' then description ~* '^\s*((Ք|ք):\s*)?(ATM[[:space:]]+[0-9]+([[:space:]·,:-]|$)|cash[[:space:]]+withdrawal([[:space:]·,:-]|$)|Կանխիկացում([[:space:]·]|$))'
     else false end, false)
   and coalesce(description !~* '(commission|\mfee\M|միջնորդավճար|комисси)', true);
$$;
revoke all on function private.is_cash_withdrawal(text,text) from public, anon, authenticated;

create function private.categorize_cash_withdrawal() returns trigger
language plpgsql security definer set search_path = '' as $$
declare target uuid; bank_code text; statement_format text; default_category uuid;
begin
  if new.transaction_type <> 'expense'
     or (tg_op = 'UPDATE' and old.categorization_source = 'manual') then
    return new;
  end if;
  select bank.code, b.format into bank_code, statement_format
    from public.import_batches b join public.banks bank on bank.id=b.bank_id
    where b.id=new.batch_id and b.user_id=new.user_id;
  if not ((bank_code='acba_am' and statement_format='acba_xlsx_v1')
       or (bank_code='ameria_am' and statement_format in ('ameria_xlsx_v1','ameria_account_xlsx_v1')))
    or not private.is_cash_withdrawal(bank_code,new.raw_description) then
    return new;
  end if;
  if statement_format='ameria_account_xlsx_v1' then
    -- The Ameria account parser marks its initial fallback as manual. Only
    -- replace that initial fallback, or preserve our own previous result.
    select c.id into default_category from public.categories c
      where c.user_id=new.user_id and c.kind='expense' and c.name='Прочие расходы'
      order by c.parent_id nulls first,c.created_at,c.id limit 1;
    if not ((tg_op='INSERT' and new.categorization_source='manual' and new.category_id=default_category)
      or (tg_op='UPDATE' and old.categorization_source='bank' and new.category_id=old.category_id)) then
      return new;
    end if;
  elsif new.categorization_source <> 'fallback' then
    return new;
  end if;
  select c.id into target from public.categories c
  where c.user_id=new.user_id and c.kind='expense' and not c.is_internal_transfer
    and lower(btrim(c.name))=lower('Снятие наличных')
  order by c.parent_id nulls first, c.created_at, c.id limit 1;
  if target is not null then
    new.category_id:=target;
    new.categorization_source:='bank';
  end if;
  return new;
end;
$$;
revoke all on function private.categorize_cash_withdrawal() from public, anon, authenticated;
-- PostgreSQL executes same-kind triggers in name order, after the existing
-- import_item_categorization trigger; manual choices stay untouched.
create trigger zz_categorize_cash_withdrawal before insert or update of raw_data on public.import_items
  for each row execute function private.categorize_cash_withdrawal();

-- Reclassify only confirmed statement postings that still have the untouched
-- fallback category. Preserve user edits, explicit rules and transfer links.
create temporary table cash_withdrawal_backfill on commit drop as
with target as (
  select distinct on (c.user_id) c.user_id,c.id
  from public.categories c where c.kind='expense' and not c.is_internal_transfer
    and lower(btrim(c.name))=lower('Снятие наличных')
  order by c.user_id,c.parent_id nulls first,c.created_at,c.id
)
  select t.id, target.id as category_id
  from public.transactions t, public.accounts a join public.banks bank on bank.id=a.bank_id and bank.code in ('acba_am','ameria_am'),
       public.import_batches b, public.categories previous, target
  where t.user_id=target.user_id and t.user_id=a.user_id and t.account_id=a.id
    and b.id=t.import_batch_id and b.user_id=t.user_id
    and ((bank.code='acba_am' and b.format='acba_xlsx_v1')
      or (bank.code='ameria_am' and b.format='ameria_xlsx_v1'))
    and previous.id=t.category_id and previous.user_id=t.user_id
    and previous.kind='expense' and previous.name='Прочие расходы'
    and t.transaction_type='expense' and t.source='statement' and t.categorization_source='fallback'
    and private.is_cash_withdrawal(bank.code,t.raw_description)
    and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id
      and t.id in(g.debit_id,g.credit_id,g.fee_id))
;
select pg_catalog.set_config('cash_radar.applying_rule','yes',true);
update public.transactions t set category_id=b.category_id
from cash_withdrawal_backfill b where t.id=b.id;
update public.transactions t set categorization_source='bank'
from cash_withdrawal_backfill b where t.id=b.id;
select pg_catalog.set_config('cash_radar.applying_rule','',true);
