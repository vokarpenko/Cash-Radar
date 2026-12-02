alter table public.notification_events
  add column matched_transaction_id uuid,
  add constraint notification_event_match_owner_fk
    foreign key (user_id, matched_transaction_id) references public.transactions(user_id,id)
    on delete set null (matched_transaction_id);

create index notification_events_matched_tx_idx
  on public.notification_events(user_id, matched_transaction_id)
  where matched_transaction_id is not null;

create or replace view public.notification_event_details with (security_invoker=true) as
select n.id,n.user_id,n.source,n.kind,n.amount::text as amount,n.currency,n.merchant,
       n.card_last4,n.occurred_at,n.time_source,n.created_at,n.dismissed_at,
       n.matched_transaction_id,t.transaction_date as matched_date,
       coalesce(nullif(t.merchant_name,''),t.raw_description) as matched_description
from public.notification_events n
left join public.transactions t on t.user_id=n.user_id and t.id=n.matched_transaction_id;

-- Search a small date window and rank equal amounts first. A hold can settle at a
-- different amount, so the user explicitly chooses the confirmed statement row.
create function public.notification_match_candidates(p_event_id uuid)
returns table(id uuid, transaction_date date, description text, account_name text,
              amount text, currency text, account_amount text, account_currency text,
              updated_at timestamptz, exact_amount boolean)
language sql stable security invoker set search_path='' as $$
  select t.id,t.transaction_date,coalesce(nullif(t.merchant_name,''),t.raw_description),a.name,
         t.amount::text,t.currency,t.account_amount::text,t.account_currency,t.updated_at,
         ((t.currency=n.currency and t.amount=n.amount)
          or (t.account_currency=n.currency and t.account_amount=n.amount)) as exact_amount
  from public.notification_events n
  join public.transactions t on t.user_id=n.user_id and t.source='statement'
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

create function public.set_notification_match(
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
      or posting.source<>'statement' or posting.status<>'confirmed'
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

create or replace function public.dismiss_notification_event(p_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  update public.notification_events set dismissed_at=now()
    where id=p_id and user_id=(select auth.uid()) and dismissed_at is null
      and matched_transaction_id is null;
  return found;
end;
$$;

revoke all on function public.notification_match_candidates(uuid),
  public.set_notification_match(uuid,uuid,timestamptz) from public,anon,authenticated;
grant execute on function public.notification_match_candidates(uuid),
  public.set_notification_match(uuid,uuid,timestamptz) to authenticated;
