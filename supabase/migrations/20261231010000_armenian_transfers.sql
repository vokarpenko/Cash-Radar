create or replace view public.account_balances with (security_invoker = true) as
select a.id, a.name, a.account_type, a.bank_id, b.name as bank_name,
       a.currency, a.initial_balance::text as initial_balance,
       (a.initial_balance + coalesce((select sum(case when t.transaction_type = 'income' then t.account_amount else -t.account_amount end)
          from public.transactions t where t.user_id = a.user_id and t.account_id = a.id), 0))::text as current_balance,
       a.is_active, a.created_at,
       exists(select 1 from public.transactions t where t.user_id = a.user_id and t.account_id = a.id) as has_transactions,
       a.statement_last4, b.code as bank_code
from public.accounts a left join public.banks b on b.id = a.bank_id;

-- A destination is an explicit user choice. Estimates are never ledger entries.
create table private.armenian_transfers (
  user_id uuid not null references auth.users(id) on delete cascade,
  debit_id uuid primary key,
  target_id uuid not null,
  bank_code text not null check (bank_code in ('acba_am','ameria_am')),
  rate numeric,
  rate_at timestamptz,
  foreign key (user_id,debit_id) references public.transactions(user_id,id) on delete cascade,
  foreign key (user_id,target_id) references public.accounts(user_id,id),
  check ((rate is null) = (rate_at is null)),
  check (rate > 0 and rate < 100000000 and rate = round(rate,8))
);
create index armenian_transfers_owner on private.armenian_transfers(user_id);
alter table private.armenian_transfers enable row level security;
revoke all on private.armenian_transfers from public, anon, authenticated, service_role;

create function public.start_armenian_transfer(
  p_event_id uuid, p_account_id uuid, p_target_id uuid, p_bank_code text,
  p_rate numeric default null, p_rate_at timestamptz default null,
  p_allow_duplicate boolean default false
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  owner_id uuid := auth.uid();
  category uuid;
  debit uuid;
begin
  if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('notification-create:' || owner_id::text,0));
  perform 1 from public.notification_events n
    join public.accounts a on a.user_id=n.user_id and a.id=p_account_id
    join public.banks b on b.id=a.bank_id and b.code='raiffeisen_ru'
    where n.user_id=owner_id and n.id=p_event_id and n.source='raiffeisen'
      and n.kind='account_debit' and n.currency='RUB' and n.equivalent_amount is null
      and a.currency='RUB' and a.is_active and a.account_type in ('bank','card')
    for update of n;
  if not found then raise exception 'Invalid debit' using errcode='22023'; end if;
  perform 1 from public.accounts a join public.banks b on b.id=a.bank_id
    where a.user_id=owner_id and a.id=p_target_id and a.is_active
      and a.currency='AMD' and a.account_type in ('bank','card')
      and b.code=p_bank_code and b.code in ('acba_am','ameria_am') for share of a;
  if not found or p_rate_at > now()+interval '1 day' or p_rate_at < '2000-01-01' then
    raise exception 'Invalid destination or rate' using errcode='22023';
  end if;
  select id into category from public.categories where user_id=owner_id
    and kind='expense' and is_internal_transfer order by created_at,id limit 1;
  debit:=public.create_notification_transaction(p_event_id,p_account_id,category,p_allow_duplicate);
  insert into private.armenian_transfers(user_id,debit_id,target_id,bank_code,rate,rate_at)
    values(owner_id,debit,p_target_id,p_bank_code,p_rate,p_rate_at);
  return debit;
end $$;

create function public.pending_armenian_transfers()
returns table(debit_id uuid,target_id uuid,target_name text,bank_code text,
  sent_on date,rubles text,rate text,rate_at timestamptz)
language sql stable security definer set search_path='' as $$
  select p.debit_id,p.target_id,a.name,p.bank_code,d.transaction_date,d.account_amount::text,p.rate::text,p.rate_at
  from private.armenian_transfers p
  join public.transactions d on d.user_id=p.user_id and d.id=p.debit_id
  join public.accounts a on a.user_id=p.user_id and a.id=p.target_id
  where p.user_id=auth.uid() order by d.transaction_date,p.debit_id
$$;

-- Stop tracking without fabricating a refund or deleting a real debit.
create function public.stop_armenian_transfer(p_debit_id uuid) returns void
language sql security definer set search_path='' as $$
  delete from private.armenian_transfers where user_id=auth.uid() and debit_id=p_debit_id
$$;

-- Reserve the outgoing posting, including against same-day RUB auto-pairing.
-- The existing auto-linker skips unique_violation when another transfer owns a posting.
create function private.reserve_armenian_debit() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from private.armenian_transfers p where p.user_id=new.user_id
    and p.debit_id in (new.debit_id,new.fee_id)) then
    raise exception 'Transfer pending' using errcode='23505';
  end if;
  return new;
end $$;
create trigger reserve_armenian_debit before insert on public.transfer_groups
  for each row execute function private.reserve_armenian_debit();

create function private.protect_armenian_debit() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from private.armenian_transfers where debit_id=old.id)
    and (new.account_id,new.transaction_type,new.transaction_date,new.account_amount,new.category_id)
      is distinct from (old.account_id,old.transaction_type,old.transaction_date,old.account_amount,old.category_id) then
    raise exception 'Stop tracking before editing this transfer' using errcode='23514';
  end if;
  return new;
end $$;
create trigger protect_armenian_debit before update of account_id,transaction_type,transaction_date,account_amount,category_id on public.transactions
  for each row execute function private.protect_armenian_debit();

alter table public.transfer_groups add column armenian_transfer boolean not null default false;
create function public.finish_armenian_transfer(
  p_debit_id uuid, p_amount numeric, p_date date, p_existing_id uuid default null,
  p_allow_duplicate boolean default false
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  owner_id uuid:=auth.uid();
  pending private.armenian_transfers%rowtype;
  sent date;
  category uuid;
  credit uuid;
  pair_id uuid;
begin
  if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_amount is null or p_amount<=0 or p_amount>=1e18 or p_amount<>round(p_amount,2)
     or p_date is null or p_date>(now() at time zone 'Asia/Yerevan')::date or p_allow_duplicate is null then
    raise exception 'Invalid amount or date' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('notification-create:' || owner_id::text,0));
  select transaction_date into sent from public.transactions
    where id=p_debit_id and user_id=owner_id for update;
  select * into pending from private.armenian_transfers
    where user_id=owner_id and debit_id=p_debit_id for update;
  if not found or sent is null or p_date<sent then
    raise exception 'Transfer unavailable' using errcode='22023';
  end if;
  perform 1 from public.accounts a join public.banks b on b.id=a.bank_id
    where a.user_id=owner_id and a.id=pending.target_id and a.is_active and a.currency='AMD'
      and b.code=pending.bank_code and a.account_type in ('bank','card') for update of a;
  if not found then raise exception 'Destination unavailable' using errcode='22023'; end if;
  if p_existing_id is not null then
    select t.id into credit from public.transactions t
    where t.user_id=owner_id and t.id=p_existing_id and t.account_id=pending.target_id
      and t.transaction_type='income' and t.account_amount=p_amount and t.transaction_date=p_date
      and t.account_currency='AMD' and t.status='confirmed' for update;
    if not found then raise exception 'Credit unavailable' using errcode='22023'; end if;
  else
    if not p_allow_duplicate and exists(select 1 from public.transactions t
        where t.user_id=owner_id and t.account_id=pending.target_id and t.transaction_type='income'
          and t.account_amount=p_amount and t.transaction_date between p_date-1 and p_date+1) then
      raise exception 'Possible duplicate transaction' using errcode='P0001';
    end if;
    select id into category from public.categories where user_id=owner_id
      and kind='income' and is_internal_transfer order by created_at,id limit 1;
    insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,
      amount,currency,account_amount,account_currency,raw_description,source,status)
    values(owner_id,pending.target_id,category,'income',p_date,p_amount,'AMD',p_amount,'AMD',
      'Перевод собственных средств из Райффайзенбанка','notification','confirmed') returning id into credit;
  end if;
  delete from private.armenian_transfers where debit_id=p_debit_id and user_id=owner_id;
  pair_id:=public.confirm_transfer(p_debit_id,credit);
  update public.transfer_groups set armenian_transfer=true where id=pair_id and user_id=owner_id;
  return pair_id;
end $$;

revoke all on function public.start_armenian_transfer(uuid,uuid,uuid,text,numeric,timestamptz,boolean),
  public.pending_armenian_transfers(),public.stop_armenian_transfer(uuid),
  public.finish_armenian_transfer(uuid,numeric,date,uuid,boolean) from public,anon;
grant execute on function public.start_armenian_transfer(uuid,uuid,uuid,text,numeric,timestamptz,boolean),
  public.pending_armenian_transfers(),public.stop_armenian_transfer(uuid),
  public.finish_armenian_transfer(uuid,numeric,date,uuid,boolean) to authenticated;

-- Statement review also covers an adjacent posting day or a different amount on
-- a same-day own transfer. Only exact, unambiguous matches can be automatic.
create or replace view public.import_transaction_candidates with (security_invoker=true) as
select i.id as item_id, i.batch_id, 'transaction'::text as candidate_type, t.id as candidate_id,
       t.transaction_date,
       case when t.account_amount<>i.account_amount then
         concat(t.raw_description,' · ',t.account_amount,' ',t.account_currency)
       else t.raw_description end as raw_description,
       t.source, null::integer as candidate_row, t.updated_at::text as version,
       timing.posted_at is not null as auto_skip
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id and b.status='ready'
join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
  and t.transaction_type=i.transaction_type and t.status='confirmed'
  and t.account_currency=b.account_currency
  and t.transaction_date between i.transaction_date-1 and i.transaction_date+1
  and ((t.account_amount=i.account_amount and t.transaction_date=i.transaction_date)
    or (i.transaction_type='income' and b.format in ('acba_account_xlsx_v1','ameria_account_xlsx_v1','acba_xlsx_v1','ameria_xlsx_v1')
      and t.source='notification' and (t.account_amount=i.account_amount or
        (t.transaction_date=i.transaction_date and exists(select 1 from public.categories c where c.id=i.category_id and c.user_id=i.user_id and c.is_internal_transfer)))
      and exists(select 1 from public.transfer_groups g where g.user_id=i.user_id and g.credit_id=t.id and g.armenian_transfer)))
cross join lateral (
 select case when b.format='raiffeisen_csv_v1' and i.statement_time is not null then
   coalesce(t.transaction_date+t.statement_time, (
    select date_trunc('minute',n.occurred_at at time zone 'Europe/Moscow')
    from public.notification_events n
    where n.user_id=t.user_id and n.matched_transaction_id=t.id and n.dismissed_at is null
    order by n.occurred_at,n.id limit 1
   )) end as posted_at
 offset 0
) timing
where case when timing.posted_at is not null then
    timing.posted_at::date=i.transaction_date and
    timing.posted_at::time-i.statement_time between interval '-6 hours' and interval '6 hours'
  else
    (t.transaction_date<>i.transaction_date or t.account_amount<>i.account_amount)
    or (t.source='notification' and t.currency=b.account_currency and t.amount=i.account_amount)
    or (t.currency=i.currency and t.amount=i.amount
      and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
      and coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))
  end;

create or replace view public.import_automatic_notification_matches with (security_invoker=true) as
select d.item_id,d.batch_id,d.candidate_type,d.candidate_id
from public.import_duplicate_candidates d
join public.import_items i on i.id=d.item_id and i.batch_id=d.batch_id
where i.duplicate_decision is null and i.commission_amount is null
 and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))>=4
 and (
   d.candidate_type='transaction' and d.source='notification' and exists (
     select 1 from public.transactions t where t.id=d.candidate_id and t.user_id=i.user_id
       and t.currency=i.currency and t.amount=i.amount and t.transaction_date=i.transaction_date and t.account_amount=i.account_amount
       and (
         coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))
         or exists (
           select 1 from public.transfer_groups g
           join public.categories c on c.user_id=g.user_id and c.id=i.category_id and c.is_internal_transfer
           join public.import_batches b on b.id=i.batch_id and b.user_id=g.user_id
           where g.armenian_transfer and g.credit_id=t.id and g.user_id=t.user_id
             and b.format in ('acba_account_xlsx_v1','ameria_account_xlsx_v1','acba_xlsx_v1','ameria_xlsx_v1')
         )
         or exists (
           select 1 from public.notification_events n
           join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
           join public.accounts a on a.id=b.account_id and a.user_id=i.user_id
           where n.user_id=i.user_id and n.matched_transaction_id=t.id
             and public.notification_has_wallet(n.id) and n.dismissed_at is null
             and n.currency=i.currency and n.amount=i.amount and n.card_last4=a.statement_last4
             and (n.occurred_at at time zone 'Asia/Yerevan')::date=i.transaction_date
             and a.account_type='card' and a.is_active
             and 1=(select count(*) from public.accounts other where other.user_id=i.user_id
               and other.is_active and other.account_type='card' and other.currency=n.currency and other.statement_last4=n.card_last4)
         )
       ))
   or d.candidate_type='notification' and exists (
     select 1 from public.notification_events n
       join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
       join public.accounts a on a.id=b.account_id and a.user_id=i.user_id
     where n.id=d.candidate_id and n.user_id=i.user_id and a.statement_last4=n.card_last4
       and 1=(select count(*) from public.accounts other left join public.banks bank on bank.id=other.bank_id
         where other.user_id=i.user_id and other.is_active and other.account_type='card' and other.currency=n.currency and other.statement_last4=n.card_last4
           and (n.source='wallet' or bank.code=case n.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' end))
       and n.currency=i.currency and n.amount=i.amount
       and (public.notification_has_wallet(n.id) or public.normalize_merchant(n.merchant)=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))))
 )
 and (select count(*) from public.import_duplicate_candidates one where one.item_id=d.item_id)=1
 and (select count(*) from public.import_duplicate_candidates reverse where reverse.batch_id=d.batch_id and reverse.candidate_type=d.candidate_type and reverse.candidate_id=d.candidate_id)=1
 -- An otherwise similar posting or another statement row makes the match ambiguous,
 -- even when its merchant text or original purchase currency differs.
 and not exists(select 1 from public.import_items other where other.batch_id=i.batch_id and other.user_id=i.user_id and other.id<>i.id
   and other.transaction_date=i.transaction_date and other.transaction_type=i.transaction_type and other.account_amount=i.account_amount)
 and not exists(select 1 from public.transactions other join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
   where other.user_id=i.user_id and other.account_id=b.account_id and other.status='confirmed'
     and other.transaction_date=i.transaction_date and other.transaction_type=i.transaction_type
     and other.account_currency=b.account_currency and other.account_amount=i.account_amount
     and (d.candidate_type<>'transaction' or other.id<>d.candidate_id));
