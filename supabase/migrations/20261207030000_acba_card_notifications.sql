alter table public.notification_events drop constraint notification_events_kind_check;
alter table public.notification_events add constraint notification_events_kind_check check (kind in ('purchase','credit','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit'));

create or replace function public.ingest_notification_event(p_device_token text,p_event jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.notification_devices%rowtype; v_id uuid; v_time timestamptz; v_amount numeric;
 v_source text; v_kind text; v_merchant text; v_currency text; v_card text; v_key text; v_time_source text;
begin
 if p_device_token is null or p_device_token !~ '^[0-9a-f]{64}$' or p_event is null or jsonb_typeof(p_event)<>'object' then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 -- Do not allow extra keys such as raw text or OTP, even from a registered device.
 if octet_length(p_event::text)>2048 or (select count(*) from jsonb_object_keys(p_event))<>9
 or exists(select 1 from jsonb_each(p_event) where jsonb_typeof(value)<>'string')
 or not p_event ?& array['event_key','source','kind','amount','currency','merchant','card_last4','occurred_at','time_source'] then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 select * into d from public.notification_devices where token_hash=encode(extensions.digest(p_device_token,'sha256'),'hex') and revoked_at is null and expires_at>now() for update;
 if not found then raise exception 'Device unavailable' using errcode='42501'; end if;
 v_key:=p_event->>'event_key'; v_source:=p_event->>'source'; v_kind:=p_event->>'kind'; v_merchant:=btrim(p_event->>'merchant'); v_currency:=p_event->>'currency'; v_card:=p_event->>'card_last4'; v_time_source:=p_event->>'time_source';
 if v_time_source is null or v_time_source not in ('bank','notification') or (v_source in ('wallet','alfa') and v_time_source<>'notification') or (v_source='ameria' and v_time_source<>'bank') or (v_source='acba' and ((v_kind in ('purchase','card_transfer','account_debit','account_credit') and v_time_source<>'notification') or (v_kind in ('pre_purchase','pre_purchase_completion') and v_time_source<>'bank'))) or v_key is null or v_key !~ '^[0-9a-f]{64}$' or v_card is null or (v_card !~ '^[0-9]{4}$' and not (v_source='alfa' and v_card=''))
 or v_currency is null or v_currency not in ('AMD','RUB','USD','EUR')
 or v_merchant is null or length(v_merchant) not between 2 and 120 or v_merchant ~ '[[:cntrl:]]' or length(regexp_replace(v_merchant,'[^0-9]','','g')) >= 4 or v_merchant ~* '(https?://|www\.|@|(^|[^[:alpha:]])otp([^[:alpha:]]|$)|one.time|pass(word|code)|verification|authentication|security.code|подтверждени[ея]|вход в (аккаунт|приложение)|(^|[^[:alpha:]])code([^[:alpha:]]|$)|парол|(^|[^[:alpha:]])код([^[:alpha:]]|$))'
 or v_source is null or v_kind is null or not ((v_source='wallet' and v_kind='purchase') or (v_source='alfa' and v_kind='credit') or (v_source='ameria' and v_kind in ('purchase','credit','pre_purchase')) or (v_source='acba' and v_kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit')))
 or coalesce(p_event->>'amount','') !~ '^[0-9]{1,16}(\.[0-9]{1,2})?$' then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 begin v_amount:=(p_event->>'amount')::numeric; v_time:=(p_event->>'occurred_at')::timestamptz;
 exception when others then raise exception 'Invalid notification' using errcode='22023'; end;
 if v_amount<=0 or v_amount>=1e18 or v_time is null or v_time<date '1900-01-01' or v_time>now()+interval '1 day' then raise exception 'Invalid notification' using errcode='22023'; end if;
 -- Serialize across devices so simultaneous delivery cannot race or consume a pair twice.
 perform pg_advisory_xact_lock(hashtextextended('notification-pair:' || d.user_id::text,0));
 select event_id into v_id from public.notification_event_aliases where user_id=d.user_id and event_key=v_key;
 if v_id is not null then return jsonb_build_object('id',v_id,'duplicate',true); end if;
 select id into v_id from public.notification_events where user_id=d.user_id and event_key=v_key;
 if v_id is not null then return jsonb_build_object('id',v_id,'duplicate',true); end if;
 -- Match a single unpaired Wallet/ACBA purchase. Do not merge ambiguous candidates.
 if v_kind='purchase' and v_source in ('wallet','acba') and v_time_source='notification' then
   select min(n.id::text)::uuid into v_id from public.notification_events n
   where n.user_id=d.user_id and n.source=case v_source when 'wallet' then 'acba' else 'wallet' end
     and n.kind='purchase' and n.time_source='notification' and n.amount=v_amount
     and n.currency=v_currency and n.card_last4=v_card
     and n.occurred_at between v_time-interval '5 minutes' and v_time+interval '5 minutes'
     and public.normalize_merchant(case when n.source='acba' then regexp_replace(n.merchant,',\s*[A-Za-z]{2,3}\s*$','') else n.merchant end)
         = public.normalize_merchant(case when v_source='acba' then regexp_replace(v_merchant,',\s*[A-Za-z]{2,3}\s*$','') else v_merchant end)
     and not exists(select 1 from public.notification_event_aliases a where a.event_id=n.id)
   having count(*)=1;
   if v_id is not null then
     insert into public.notification_event_aliases(user_id,event_key,event_id) values(d.user_id,v_key,v_id);
     return jsonb_build_object('id',v_id,'duplicate',true);
   end if;
 end if;
 if (select count(*) from public.notification_events where device_id=d.id and created_at>=now()-interval '1 day')>=1000 then raise exception 'Device rate limit' using errcode='54000'; end if;
 insert into public.notification_events(user_id,device_id,event_key,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source)
 values(d.user_id,d.id,v_key,v_source,v_kind,v_amount,v_currency,v_merchant,v_card,v_time,v_time_source) returning id into v_id;
 return jsonb_build_object('id',v_id,'duplicate',false);
end $$;

create or replace function public.create_notification_transaction(p_event_id uuid,p_account_id uuid,p_category_id uuid,p_allow_duplicate boolean default false)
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
 direction:=case when event.kind in ('credit','account_credit') then 'income' else 'expense' end;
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
    and t.transaction_type=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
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
      or posting.transaction_type<>case when event.kind in ('credit','account_credit') then 'income' else 'expense' end
      or event.currency not in (posting.currency,posting.account_currency)
      or abs(posting.transaction_date-(event.occurred_at at time zone 'Asia/Yerevan')::date)>3
  ) then
    raise exception 'Notification match changed or is ineligible' using errcode='22023';
  end if;
  update public.notification_events set matched_transaction_id=p_transaction_id
    where id=event.id;
end;
$$;


create or replace function public.notification_suggested_account(p_event_id uuid) returns uuid
language plpgsql stable security definer set search_path='' as $$
declare
 owner_id uuid := auth.uid(); event public.notification_events%rowtype;
 bank_code text; suggested uuid; alternatives integer;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into event from public.notification_events
  where id=p_event_id and user_id=owner_id and dismissed_at is null and matched_transaction_id is null;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 bank_code:=case event.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' end;
 -- A Wallet event can be the first half of a paired ACBA purchase.
 if event.source='wallet' and exists(select 1 from public.notification_event_aliases a where a.user_id=owner_id and a.event_id=event.id) then
   bank_code:='acba_am';
 end if;
 if event.card_last4 ~ '^[0-9]{4}$' then
  -- Explicitly configured identifiers are authoritative and must be unique.
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a left join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and a.currency=event.currency
    and a.account_type in ('bank','card') and a.statement_last4=event.card_last4
    and (bank_code is null or b.code=bank_code);
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
  select count(distinct a.id),min(a.id::text)::uuid into alternatives,suggested
  from public.notification_events n
  join public.transactions t on t.id=n.matched_transaction_id and t.user_id=owner_id and t.status='confirmed'
  join public.accounts a on a.id=t.account_id and a.user_id=owner_id and a.is_active and a.currency=event.currency
  left join public.banks b on b.id=a.bank_id
  where n.user_id=owner_id and n.id<>event.id and n.card_last4=event.card_last4 and n.currency=event.currency
    and (bank_code is null or b.code=bank_code)
    and a.statement_last4 is null;
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
  -- A card suffix in the account name is useful only if it identifies one account.
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a left join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and a.currency=event.currency
    and a.account_type in ('bank','card') and (bank_code is null or b.code=bank_code)
    and a.statement_last4 is null
    and rtrim(a.name) ~ ('(^|[^0-9])' || event.card_last4 || '$');
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
 end if;
 if bank_code is not null and event.kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit') then
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and a.currency=event.currency
    and a.account_type='card' and b.code=bank_code;
  if alternatives=1 and not exists(
    select 1 from public.accounts a where a.id=suggested and event.card_last4 ~ '^[0-9]{4}$'
      and (a.statement_last4 is not null and a.statement_last4 <> event.card_last4
        or rtrim(a.name) ~ '(^|[^0-9])[0-9]{4}$'
      and rtrim(a.name) !~ ('(^|[^0-9])' || event.card_last4 || '$'))
  ) then return suggested; end if;
  if alternatives>0 then return null; end if;
 end if;
 if bank_code is not null then
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and a.currency=event.currency and b.code=bank_code;
  if alternatives=1 and not exists(
    select 1 from public.accounts a where a.id=suggested and event.card_last4 ~ '^[0-9]{4}$'
      and (a.statement_last4 is not null and a.statement_last4 <> event.card_last4
        or rtrim(a.name) ~ '(^|[^0-9])[0-9]{4}$'
      and rtrim(a.name) !~ ('(^|[^0-9])' || event.card_last4 || '$'))
  ) then return suggested; end if;
 end if;
 return null;
end $$;
revoke all on function public.notification_suggested_account(uuid) from public,anon;
grant execute on function public.notification_suggested_account(uuid) to authenticated;


-- Create both sides atomically, and link the card side to the originating event.
create function public.create_notification_transfer(p_event_id uuid,p_card_id uuid,p_deposit_id uuid,p_allow_duplicate boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 owner_id uuid := auth.uid(); event public.notification_events%rowtype;
 card public.accounts%rowtype; deposit public.accounts%rowtype;
 event_date date; group_id uuid; card_entry uuid;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_allow_duplicate is null then raise exception 'Invalid duplicate decision' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null for update;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.matched_transaction_id is not null then raise exception 'Notification already linked' using errcode='22023'; end if;
 if event.source<>'acba' or event.kind not in ('account_debit','account_credit') or p_card_id=p_deposit_id then raise exception 'Invalid transfer event' using errcode='22023'; end if;
 select * into card from public.accounts where id=p_card_id and user_id=owner_id and is_active for share;
 select * into deposit from public.accounts where id=p_deposit_id and user_id=owner_id and is_active for share;
 if card.id is null or deposit.id is null or card.account_type<>'card' or deposit.account_type<>'bank'
   or card.bank_id is distinct from deposit.bank_id or card.currency<>event.currency or deposit.currency<>event.currency
   or not exists(select 1 from public.banks where id=card.bank_id and code='acba_am')
   or (card.statement_last4 is not null and card.statement_last4<>event.card_last4) then
   raise exception 'Account unavailable or currency differs' using errcode='22023';
 end if;
 event_date := (event.occurred_at at time zone 'Asia/Yerevan')::date;
 if not p_allow_duplicate and exists(select 1 from public.transactions t
   where t.user_id=owner_id and t.account_id=card.id and t.transaction_type=case when event.kind='account_credit' then 'income' else 'expense' end
     and t.currency=event.currency and t.amount=event.amount and t.transaction_date between event_date-1 and event_date+1) then
   raise exception 'Possible duplicate transaction' using errcode='P0001';
 end if;
 group_id:=public.create_manual_transfer(
   case when event.kind='account_debit' then card.id else deposit.id end,
   case when event.kind='account_debit' then deposit.id else card.id end,
   event_date,event.amount,event.amount,0,event.merchant,event.id);
 select case when event.kind='account_debit' then debit_id else credit_id end into card_entry
   from public.transfer_groups where id=group_id and user_id=owner_id;
 update public.notification_events set matched_transaction_id=card_entry where id=event.id and user_id=owner_id;
 return group_id;
end $$;
revoke all on function public.create_notification_transfer(uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.create_notification_transfer(uuid,uuid,uuid,boolean) to authenticated;
