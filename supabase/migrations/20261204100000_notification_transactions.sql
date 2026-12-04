-- Retain the notification source and reconcile potential duplicates with statements.
alter table public.transactions drop constraint transactions_source_check;
alter table public.transactions add constraint transactions_source_check check (source in ('manual','statement','notification'));
alter table public.transactions drop constraint transactions_source_batch_consistent;
alter table public.transactions add constraint transactions_source_batch_consistent check ((source in ('manual','notification') and import_batch_id is null) or (source='statement' and import_batch_id is not null));

create function public.create_notification_transaction(p_event_id uuid,p_account_id uuid,p_category_id uuid,p_allow_duplicate boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare owner_id uuid := auth.uid(); event public.notification_events%rowtype; account public.accounts%rowtype; entry_id uuid; direction text; event_date date;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_allow_duplicate is null then raise exception 'Invalid duplicate decision' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null for update;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.matched_transaction_id is not null then raise exception 'Notification already linked' using errcode='22023'; end if;
 select * into account from public.accounts where id=p_account_id and user_id=owner_id and is_active for share;
 if not found or account.currency<>event.currency then raise exception 'Account unavailable or currency differs' using errcode='22023'; end if;
 direction:=case when event.kind='credit' then 'income' else 'expense' end;
 if not exists(select 1 from public.categories where id=p_category_id and user_id=owner_id and kind=direction) then
   raise exception 'Invalid category' using errcode='22023';
 end if;
 event_date:=(event.occurred_at at time zone 'Asia/Yerevan')::date;
 -- Similar transactions are only a warning; the user decides whether to create another.
 if not p_allow_duplicate and exists(select 1 from public.transactions t
   where t.user_id=owner_id and t.account_id=account.id and t.transaction_type=direction
     and t.currency=event.currency and t.amount=event.amount
     and t.transaction_date between event_date-1 and event_date+1) then
   raise exception 'Possible duplicate transaction' using errcode='P0001';
 end if;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,account.id,p_category_id,direction,event_date,event.amount,event.currency,event.amount,account.currency,event.merchant,'notification','confirmed') returning id into entry_id;
 update public.notification_events set matched_transaction_id=entry_id where id=event.id and user_id=owner_id;
 return entry_id;
end $$;
revoke all on function public.create_notification_transaction(uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.create_notification_transaction(uuid,uuid,uuid,boolean) to authenticated;

create or replace function public.notification_match_candidates(p_event_id uuid)
returns table(id uuid, transaction_date date, description text, account_name text,
              amount text, currency text, account_amount text, account_currency text,
              updated_at timestamptz, exact_amount boolean)
language sql stable security invoker set search_path='' as $$
  select t.id,t.transaction_date,coalesce(nullif(t.merchant_name,''),t.raw_description),a.name,
         t.amount::text,t.currency,t.account_amount::text,t.account_currency,t.updated_at,
         ((t.currency=n.currency and t.amount=n.amount)
          or (t.account_currency=n.currency and t.account_amount=n.amount)) as exact_amount
  from public.notification_events n
  join public.transactions t on t.user_id=n.user_id and t.source in ('statement','notification','manual')
    and t.status='confirmed'
    and t.transaction_type=case when n.kind='credit' then 'income' else 'expense' end
    and n.currency in (t.currency,t.account_currency)
    and t.transaction_date between (n.occurred_at at time zone 'Asia/Yerevan')::date - 3
                               and (n.occurred_at at time zone 'Asia/Yerevan')::date + 3
  join public.accounts a on a.user_id=t.user_id and a.id=t.account_id
  where n.user_id=(select auth.uid()) and n.id=p_event_id and n.dismissed_at is null
    and n.matched_transaction_id is null
  order by exact_amount desc,
           abs(t.transaction_date-(n.occurred_at at time zone 'Asia/Yerevan')::date),
           t.transaction_date desc,t.id
  limit 30;
$$;

create or replace function public.set_notification_match(
  p_event_id uuid,p_transaction_id uuid default null,p_transaction_version timestamptz default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  owner_id uuid := (select auth.uid());
  event public.notification_events%rowtype;
  posting public.transactions%rowtype;
begin
  if owner_id is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  -- Lock the transaction first, matching deletion's lock order with the FK.
  if p_transaction_id is not null then
    select * into posting from public.transactions
      where user_id=owner_id and id=p_transaction_id for share;
    if not found then
      raise exception 'Transaction unavailable' using errcode='42501';
    end if;
  end if;
  select * into event from public.notification_events
    where user_id=owner_id and id=p_event_id and dismissed_at is null for update;
  if not found then
    raise exception 'Notification unavailable' using errcode='42501';
  end if;
  if event.matched_transaction_id is not distinct from p_transaction_id then
    return;
  end if;
  if p_transaction_id is not null and (
      event.matched_transaction_id is not null
      or posting.updated_at is distinct from p_transaction_version
      or posting.source not in ('statement','notification','manual') or posting.status<>'confirmed'
      or posting.transaction_type<>case when event.kind='credit' then 'income' else 'expense' end
      or event.currency not in (posting.currency,posting.account_currency)
      or abs(posting.transaction_date-(event.occurred_at at time zone 'Asia/Yerevan')::date)>3
  ) then
    raise exception 'Notification match changed or is ineligible' using errcode='22023';
  end if;
  update public.notification_events set matched_transaction_id=p_transaction_id
    where id=event.id;
end;
$$;

create or replace view public.import_duplicate_candidates with (security_invoker=true) as
select i.id as item_id, i.batch_id, 'transaction'::text as candidate_type, t.id as candidate_id,
       t.transaction_date, t.raw_description, t.source, null::integer as candidate_row, t.updated_at::text as version
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
  and t.transaction_type=i.transaction_type and t.currency=i.currency
  and t.amount=i.amount and t.account_currency=b.account_currency and t.account_amount=i.account_amount
  and t.transaction_date between i.transaction_date - 2 and i.transaction_date + 2
  and ((length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
    and coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))
    or (t.source='notification' and abs(t.transaction_date-i.transaction_date)<=1))
where b.status = 'ready'
union all
select i.id, i.batch_id, 'file'::text, j.id, j.transaction_date, j.raw_description,
       'statement'::text, j.row_number, j.id::text
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
join public.import_items j on j.user_id=i.user_id and j.batch_id=i.batch_id and j.id<>i.id
  and j.transaction_type=i.transaction_type and j.currency=i.currency and j.amount=i.amount
  and j.account_amount=i.account_amount and j.transaction_date between i.transaction_date - 2 and i.transaction_date + 2
  and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
  and coalesce(nullif(j.normalized_merchant,''),public.normalize_merchant(j.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))
where b.status = 'ready';
