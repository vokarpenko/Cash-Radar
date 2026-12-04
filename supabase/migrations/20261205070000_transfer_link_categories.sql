-- Linked transfer legs use dedicated categories; keep their original category
-- and provenance so unlinking restores the user's previous state.
alter table public.transfer_groups
  add column debit_previous_category_id uuid,
  add column credit_previous_category_id uuid,
  add column debit_previous_categorization_source text,
  add column credit_previous_categorization_source text,
  add constraint transfer_groups_debit_previous_category_fk
    foreign key (user_id, debit_previous_category_id) references public.categories(user_id, id),
  add constraint transfer_groups_credit_previous_category_fk
    foreign key (user_id, credit_previous_category_id) references public.categories(user_id, id);

-- Existing links also receive transfer categories. Save their current values
-- first; old groups with no saved values are still safely unlinkable.
update public.transfer_groups g
set debit_previous_category_id = d.category_id,
    credit_previous_category_id = c.category_id,
    debit_previous_categorization_source = d.categorization_source,
    credit_previous_categorization_source = c.categorization_source
from public.transactions d, public.transactions c
where d.user_id = g.user_id and d.id = g.debit_id
  and c.user_id = g.user_id and c.id = g.credit_id
  and g.debit_previous_category_id is null
  and g.credit_previous_category_id is null;

-- This one-time backfill updates linked rows while preserving the normal guard
-- against editing linked operations after migration.
select pg_catalog.set_config('cash_radar.applying_rule', 'yes', true);
alter table public.transactions disable trigger transactions_protect_transfer;

with transfer_categories as (
  select distinct on (user_id, kind) user_id, kind, id
  from public.categories
  where is_internal_transfer and kind in ('expense', 'income')
  order by user_id, kind, created_at, id
)
update public.transactions t
set category_id = c.id
from public.transfer_groups g
join transfer_categories c on c.user_id = g.user_id and c.kind = 'expense'
where t.user_id = g.user_id and t.id = g.debit_id
  and t.category_id is distinct from c.id;

with transfer_categories as (
  select distinct on (user_id, kind) user_id, kind, id
  from public.categories
  where is_internal_transfer and kind in ('expense', 'income')
  order by user_id, kind, created_at, id
)
update public.transactions t
set category_id = c.id
from public.transfer_groups g
join transfer_categories c on c.user_id = g.user_id and c.kind = 'income'
where t.user_id = g.user_id and t.id = g.credit_id
  and t.category_id is distinct from c.id;

update public.transactions t
set categorization_source = g.debit_previous_categorization_source
from public.transfer_groups g
where t.user_id = g.user_id and t.id = g.debit_id
  and g.debit_previous_categorization_source is not null
  and t.categorization_source is distinct from g.debit_previous_categorization_source;

update public.transactions t
set categorization_source = g.credit_previous_categorization_source
from public.transfer_groups g
where t.user_id = g.user_id and t.id = g.credit_id
  and g.credit_previous_categorization_source is not null
  and t.categorization_source is distinct from g.credit_previous_categorization_source;

alter table public.transactions enable trigger transactions_protect_transfer;
select pg_catalog.set_config('cash_radar.applying_rule', '', true);

create or replace function public.confirm_transfer(
  p_debit uuid,
  p_credit uuid,
  p_fee uuid default null,
  p_debit_version timestamptz default null,
  p_credit_version timestamptz default null,
  p_fee_version timestamptz default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := (select auth.uid());
  d public.transactions%rowtype;
  c public.transactions%rowtype;
  f public.transactions%rowtype;
  v_id uuid;
  v_debit_transfer_category uuid;
  v_credit_transfer_category uuid;
  v_old_flag text;
begin
  if v_user is null or p_debit is null or p_credit is null or p_debit = p_credit or p_fee in (p_debit, p_credit) then
    raise exception 'Invalid transfer' using errcode = '22023';
  end if;

  perform 1 from public.transactions
  where user_id = v_user and id in (p_debit, p_credit, p_fee)
  order by id for update;
  select * into d from public.transactions where user_id = v_user and id = p_debit;
  select * into c from public.transactions where user_id = v_user and id = p_credit;
  if d.id is null or c.id is null or d.transaction_type <> 'expense'
     or c.transaction_type <> 'income' or d.account_id = c.account_id then
    raise exception 'Transfer operations unavailable' using errcode = '22023';
  end if;
  if (p_debit_version is not null and d.updated_at is distinct from p_debit_version)
     or (p_credit_version is not null and c.updated_at is distinct from p_credit_version) then
    raise exception 'Transfer operations changed; refresh before confirmation' using errcode = '40001';
  end if;
  if p_fee is not null then
    select * into f from public.transactions where user_id = v_user and id = p_fee;
    if f.id is null or f.transaction_type <> 'expense' or f.account_id <> d.account_id then
      raise exception 'Fee operation unavailable' using errcode = '22023';
    end if;
    if p_fee_version is not null and f.updated_at is distinct from p_fee_version then
      raise exception 'Transfer operation changed; refresh before confirmation' using errcode = '40001';
    end if;
  end if;
  if exists (
    select 1 from public.transfer_groups g
    where g.user_id = v_user
      and (g.debit_id in (p_debit, p_credit, p_fee)
        or g.credit_id in (p_debit, p_credit, p_fee)
        or g.fee_id in (p_debit, p_credit, p_fee))
  ) then
    raise exception 'Operation already linked' using errcode = '23505';
  end if;

  select id into v_debit_transfer_category
  from public.categories
  where user_id = v_user and kind = 'expense' and is_internal_transfer
  order by created_at, id limit 1;
  select id into v_credit_transfer_category
  from public.categories
  where user_id = v_user and kind = 'income' and is_internal_transfer
  order by created_at, id limit 1;
  if v_debit_transfer_category is null or v_credit_transfer_category is null then
    raise exception 'Internal transfer categories unavailable' using errcode = '22023';
  end if;

  v_old_flag := current_setting('cash_radar.applying_rule', true);
  perform pg_catalog.set_config('cash_radar.applying_rule', 'yes', true);
  update public.transactions set category_id = v_debit_transfer_category
  where user_id = v_user and id = p_debit and category_id is distinct from v_debit_transfer_category;
  update public.transactions set category_id = v_credit_transfer_category
  where user_id = v_user and id = p_credit and category_id is distinct from v_credit_transfer_category;
  perform pg_catalog.set_config('cash_radar.applying_rule', coalesce(v_old_flag, ''), true);

  insert into public.transfer_groups(
    user_id, debit_id, credit_id, fee_id,
    debit_previous_category_id, credit_previous_category_id,
    debit_previous_categorization_source, credit_previous_categorization_source
  ) values (
    v_user, p_debit, p_credit, p_fee,
    d.category_id, c.category_id,
    d.categorization_source, c.categorization_source
  ) returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.unlink_transfer(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := (select auth.uid());
  g public.transfer_groups%rowtype;
  v_old_flag text;
begin
  select * into g from public.transfer_groups
  where id = p_id and user_id = v_user for update;
  if not found then raise exception 'Transfer unavailable' using errcode = '42501'; end if;

  perform 1 from public.transactions
  where user_id = v_user and id in (g.debit_id, g.credit_id, g.fee_id)
  order by id for update;
  if g.automatic then
    insert into private.auto_transfer_exclusions(user_id, debit_id, credit_id)
    values (g.user_id, g.debit_id, g.credit_id)
    on conflict do nothing;
  end if;
  delete from public.transfer_groups where id = g.id and user_id = v_user;

  v_old_flag := current_setting('cash_radar.applying_rule', true);
  perform pg_catalog.set_config('cash_radar.applying_rule', 'yes', true);
  if g.debit_previous_category_id is not null then
    update public.transactions set category_id = g.debit_previous_category_id
    where user_id = v_user and id = g.debit_id
      and category_id is distinct from g.debit_previous_category_id;
  end if;
  if g.credit_previous_category_id is not null then
    update public.transactions set category_id = g.credit_previous_category_id
    where user_id = v_user and id = g.credit_id
      and category_id is distinct from g.credit_previous_category_id;
  end if;
  if g.debit_previous_categorization_source is not null then
    update public.transactions set categorization_source = g.debit_previous_categorization_source
    where user_id = v_user and id = g.debit_id
      and categorization_source is distinct from g.debit_previous_categorization_source;
  end if;
  if g.credit_previous_categorization_source is not null then
    update public.transactions set categorization_source = g.credit_previous_categorization_source
    where user_id = v_user and id = g.credit_id
      and categorization_source is distinct from g.credit_previous_categorization_source;
  end if;
  perform pg_catalog.set_config('cash_radar.applying_rule', coalesce(v_old_flag, ''), true);
end;
$$;
