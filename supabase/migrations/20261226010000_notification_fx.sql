-- Preserve the original amount for matching. A bank equivalent is authoritative;
-- an optional rate snapshot is only an estimate for an AMD account.
alter table public.notification_events
  drop constraint notification_events_currency_check,
  add constraint notification_events_currency_check check(currency in ('AMD','RUB','USD','EUR','CNY')),
  add column equivalent_amount numeric,
  add column equivalent_currency text,
  add column rate_bank text,
  add column rate_value numeric,
  add column rate_at timestamptz,
  add constraint notification_equivalent_valid check (
    (equivalent_currency is null and equivalent_amount is null)
    or (equivalent_currency is not null and equivalent_currency in ('AMD','USD','RUB','EUR')
      and equivalent_currency<>currency and equivalent_amount is not null
      and equivalent_amount>0 and equivalent_amount<1e18 and equivalent_amount=round(equivalent_amount,2))
  ),
  add constraint notification_quote_valid check (
    num_nonnulls(rate_bank,rate_value,rate_at)=0 or
    (num_nonnulls(rate_bank,rate_value,rate_at)=3 and rate_bank in ('acba','ameria')
      and rate_value>0 and equivalent_currency is not null and equivalent_currency='AMD'
      and equivalent_amount=round(amount*rate_value,2))
  );

create or replace view public.notification_event_details with (security_invoker=true) as
select n.id,n.user_id,n.source,n.kind,n.amount::text as amount,n.currency,n.merchant,
       n.card_last4,n.occurred_at,n.time_source,n.created_at,n.dismissed_at,
       n.matched_transaction_id,t.transaction_date as matched_date,
       coalesce(nullif(t.merchant_name,''),t.raw_description) as matched_description,
       n.equivalent_amount::text as equivalent_amount,n.equivalent_currency,
       n.rate_bank,n.rate_value::text as rate_value,n.rate_at
from public.notification_events n
left join public.transactions t on t.user_id=n.user_id and t.id=n.matched_transaction_id;

create or replace function public.ingest_notification_event(p_device_token text,p_event jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.notification_devices%rowtype; v_id uuid; v_time timestamptz; v_amount numeric;
 v_equivalent numeric; v_target_code text; v_bank text; v_rate numeric; v_as_of timestamptz;
 v_source text; v_kind text; v_merchant text; v_currency text; v_card text; v_key text; v_time_source text; v_target text;
begin
 if p_device_token is null or p_device_token !~ '^[0-9a-f]{64}$' or p_event is null or jsonb_typeof(p_event)<>'object' then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 -- Do not allow extra keys such as raw text or OTP, even from a registered device.
 if octet_length(p_event::text)>2048 or p_event - array[
  'event_key','source','kind','amount','currency','merchant','card_last4','occurred_at','time_source',
  'target_last4','equivalent_amount','equivalent_currency','rate_bank','rate_value','rate_at'
 ] <> '{}'::jsonb
 or exists(select 1 from jsonb_each(p_event) where jsonb_typeof(value)<>'string')
 or not p_event ?& array['event_key','source','kind','amount','currency','merchant','card_last4','occurred_at','time_source'] then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 select * into d from public.notification_devices where token_hash=encode(extensions.digest(p_device_token,'sha256'),'hex') and revoked_at is null and expires_at>now() for update;
 if not found then raise exception 'Device unavailable' using errcode='42501'; end if;
 v_key:=p_event->>'event_key'; v_source:=p_event->>'source'; v_kind:=p_event->>'kind'; v_merchant:=btrim(p_event->>'merchant'); v_currency:=p_event->>'currency'; v_card:=p_event->>'card_last4'; v_time_source:=p_event->>'time_source'; v_target:=p_event->>'target_last4';
 if v_time_source is null or v_time_source not in ('bank','notification') or (v_source in ('wallet','alfa','sber','raiffeisen') and v_time_source<>'notification') or (v_source='ameria' and v_time_source<>'bank') or (v_source='acba' and ((v_kind in ('purchase','card_transfer','account_debit','account_credit') and v_time_source<>'notification') or (v_kind in ('pre_purchase','pre_purchase_completion') and v_time_source<>'bank'))) or v_key is null or v_key !~ '^[0-9a-f]{64}$' or v_card is null or (v_card !~ '^[0-9]{4}$' and not (v_source='alfa' and v_card=''))
 or v_currency is null or (v_currency not in ('AMD','RUB','USD','EUR') and not (v_currency='CNY' and (v_source='acba' or v_source='ameria') and v_kind in ('purchase','pre_purchase','pre_purchase_completion','credit')))
 or v_merchant is null or length(v_merchant) not between 2 and 120 or v_merchant ~ '[[:cntrl:]]' or length(regexp_replace(v_merchant,'[^0-9]','','g')) >= 4 or v_merchant ~* '(https?://|www\.|@|(^|[^[:alpha:]])otp([^[:alpha:]]|$)|one.time|pass(word|code)|verification|authentication|security.code|подтверждени[ея]|вход в (аккаунт|приложение)|(^|[^[:alpha:]])code([^[:alpha:]]|$)|парол|(^|[^[:alpha:]])код([^[:alpha:]]|$))'
 or v_source is null or v_kind is null or not ((v_source='wallet' and v_kind='purchase') or (v_source='sber' and v_kind='credit') or (v_source='raiffeisen' and v_kind in ('credit','own_transfer','account_debit')) or (v_source='alfa' and v_kind in ('credit','own_transfer','own_accounts')) or (v_source='ameria' and v_kind in ('purchase','credit','pre_purchase')) or (v_source='acba' and v_kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit')))
 or (v_kind='own_accounts' and (v_target is null or v_target !~ '^[0-9]{4}$' or v_target=v_card or v_card !~ '^[0-9]{4}$'))
 or (v_kind<>'own_accounts' and v_target is not null)
 or coalesce(p_event->>'amount','') !~ '^[0-9]{1,16}(\.[0-9]{1,2})?$' then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 begin v_amount:=(p_event->>'amount')::numeric; v_time:=(p_event->>'occurred_at')::timestamptz;
 exception when others then raise exception 'Invalid notification' using errcode='22023'; end;
 if v_amount<=0 or v_amount>=1e18 or v_time is null or v_time<date '1900-01-01' or v_time>now()+interval '1 day' then raise exception 'Invalid notification' using errcode='22023'; end if;
 if p_event ?| array['equivalent_amount','equivalent_currency','rate_bank','rate_value','rate_at'] then
   v_target_code:=p_event->>'equivalent_currency';
   if v_source not in ('acba','ameria') or v_kind not in ('purchase','pre_purchase','pre_purchase_completion','credit')
     or v_target_code is null or v_target_code=v_currency or v_target_code not in ('AMD','RUB','USD','EUR')
     or coalesce(p_event->>'equivalent_amount','') !~ '^[0-9]{1,18}(\.[0-9]{1,2})?$' then
     raise exception 'Invalid equivalent' using errcode='22023';
   end if;
   v_equivalent:=(p_event->>'equivalent_amount')::numeric;
   if v_equivalent<=0 then raise exception 'Invalid equivalent' using errcode='22023'; end if;
   if p_event ?| array['rate_bank','rate_value','rate_at'] then
     v_bank:=p_event->>'rate_bank';
     if v_target_code<>'AMD' or v_bank is null or v_bank not in (v_source,'ameria')
       or coalesce(p_event->>'rate_value','') !~ '^[0-9]{1,8}(\.[0-9]{1,8})?$'
       or coalesce(p_event->>'rate_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$' then
       raise exception 'Invalid quote' using errcode='22023';
     end if;
     begin v_as_of:=(p_event->>'rate_at')::timestamptz;
     exception when others then raise exception 'Invalid quote date' using errcode='22023'; end;
     v_rate:=(p_event->>'rate_value')::numeric;
     if v_as_of<date '2000-01-01' or v_as_of>now()+interval '1 day' or round(v_amount*v_rate,2)<>v_equivalent then
       raise exception 'Inconsistent quote' using errcode='22023';
     end if;
   end if;
 end if;
 -- Serialize across devices so simultaneous delivery cannot race or consume a pair twice.
 perform pg_advisory_xact_lock(hashtextextended('notification-pair:' || d.user_id::text,0));
 select event_id into v_id from public.notification_event_aliases where user_id=d.user_id and event_key=v_key;
 if v_id is null then
   select id into v_id from public.notification_events where user_id=d.user_id and event_key=v_key;
 end if;
 if v_id is not null then
   -- A rescan may recover an unavailable quote. Do not reprice retries.
   if v_equivalent is not null then
     update public.notification_events set equivalent_amount=v_equivalent,equivalent_currency=v_target_code,
       rate_bank=v_bank,rate_value=v_rate,rate_at=v_as_of
     where id=v_id and user_id=d.user_id and matched_transaction_id is null and dismissed_at is null
       and (source=v_source or (source='wallet' and v_source='acba')) and kind=v_kind
       and amount=v_amount and currency=v_currency and card_last4=v_card
       and (equivalent_amount is null or (rate_bank is not null and v_bank is null));
   end if;
   return jsonb_build_object('id',v_id,'duplicate',true);
 end if;
 -- Collapse matching Wallet purchases and their ACBA counterparts within four hours.
 -- Anchoring the window to the original event prevents repeated deliveries extending it.
 if v_kind='purchase' and v_source in ('wallet','acba') and v_time_source='notification' then
   select min(n.id::text)::uuid into v_id from public.notification_events n
   where n.user_id=d.user_id and n.source in ('wallet','acba')
     and n.kind='purchase' and n.time_source='notification' and n.amount=v_amount
     and n.currency=v_currency and n.card_last4=v_card
     and abs(extract(epoch from (n.occurred_at-v_time))) < 14400
     and (v_source='wallet' or n.source='wallet' or exists(
       select 1 from public.notification_event_aliases a
       where a.event_id=n.id and a.source='wallet'))
     and public.normalize_merchant(case when n.source='acba' then regexp_replace(n.merchant,',\s*[A-Za-z]{2,3}\s*$','') else n.merchant end)
         = public.normalize_merchant(case when v_source='acba' then regexp_replace(v_merchant,',\s*[A-Za-z]{2,3}\s*$','') else v_merchant end)
   having count(*)=1;
   if v_id is not null then
     -- Wallet may arrive first. Never replace a bank amount with an estimate.
     if v_equivalent is not null then
       update public.notification_events set equivalent_amount=v_equivalent,equivalent_currency=v_target_code,
         rate_bank=v_bank,rate_value=v_rate,rate_at=v_as_of
       where id=v_id and user_id=d.user_id and matched_transaction_id is null
         and (equivalent_amount is null or (rate_bank is not null and v_bank is null));
     end if;
     insert into public.notification_event_aliases(user_id,event_key,event_id,source) values(d.user_id,v_key,v_id,v_source);
     return jsonb_build_object('id',v_id,'duplicate',true);
   end if;
 end if;
 if (select count(*) from public.notification_events where device_id=d.id and created_at>=now()-interval '1 day')>=1000 then raise exception 'Device rate limit' using errcode='54000'; end if;
 insert into public.notification_events(user_id,device_id,event_key,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source,target_last4,
   equivalent_amount,equivalent_currency,rate_bank,rate_value,rate_at)
 values(d.user_id,d.id,v_key,v_source,v_kind,v_amount,v_currency,v_merchant,v_card,v_time,v_time_source,v_target,
   v_equivalent,v_target_code,v_bank,v_rate,v_as_of) returning id into v_id;
 return jsonb_build_object('id',v_id,'duplicate',false);
end $$;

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
 bank_code:=case event.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' when 'sber' then 'sber_ru' when 'raiffeisen' then 'raiffeisen_ru' end;
 -- A Wallet event can be the first half of a paired ACBA purchase.
 if event.source='wallet' and exists(select 1 from public.notification_event_aliases a where a.user_id=owner_id and a.event_id=event.id and a.source='acba') then
   bank_code:='acba_am';
 end if;
 if event.card_last4 ~ '^[0-9]{4}$' then
  -- Explicitly configured identifiers are authoritative and must be unique.
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a left join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and (a.currency=coalesce(event.equivalent_currency,event.currency)
    or (event.rate_bank is not null and a.currency=event.currency))
    and a.account_type in ('bank','card') and a.statement_last4=event.card_last4
    and (bank_code is null or b.code=bank_code);
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
  select count(distinct a.id),min(a.id::text)::uuid into alternatives,suggested
  from public.notification_events n
  join public.transactions t on t.id=n.matched_transaction_id and t.user_id=owner_id and t.status='confirmed'
  join public.accounts a on a.id=t.account_id and a.user_id=owner_id and a.is_active and (a.currency=coalesce(event.equivalent_currency,event.currency)
    or (event.rate_bank is not null and a.currency=event.currency))
  left join public.banks b on b.id=a.bank_id
  where n.user_id=owner_id and n.id<>event.id and n.card_last4=event.card_last4 and a.currency in (n.currency,n.equivalent_currency)
    and (bank_code is null or b.code=bank_code)
    and a.statement_last4 is null;
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
  -- A card suffix in the account name is useful only if it identifies one account.
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a left join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and (a.currency=coalesce(event.equivalent_currency,event.currency)
    or (event.rate_bank is not null and a.currency=event.currency))
    and a.account_type in ('bank','card') and (bank_code is null or b.code=bank_code)
    and a.statement_last4 is null
    and rtrim(a.name) ~ ('(^|[^0-9])' || event.card_last4 || '$');
  if alternatives=1 then return suggested; end if;
  if alternatives>1 then return null; end if;
 end if;
 if bank_code is not null and event.kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit','own_transfer','own_accounts') then
  select count(*),min(a.id::text)::uuid into alternatives,suggested
  from public.accounts a join public.banks b on b.id=a.bank_id
  where a.user_id=owner_id and a.is_active and (a.currency=coalesce(event.equivalent_currency,event.currency)
    or (event.rate_bank is not null and a.currency=event.currency))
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
  where a.user_id=owner_id and a.is_active and (a.currency=coalesce(event.equivalent_currency,event.currency)
    or (event.rate_bank is not null and a.currency=event.currency)) and b.code=bank_code;
  if alternatives=1 and not exists(
    select 1 from public.accounts a where a.id=suggested and event.card_last4 ~ '^[0-9]{4}$'
      and (a.statement_last4 is not null and a.statement_last4 <> event.card_last4
        or rtrim(a.name) ~ '(^|[^0-9])[0-9]{4}$'
      and rtrim(a.name) !~ ('(^|[^0-9])' || event.card_last4 || '$'))
  ) then return suggested; end if;
 end if;
 return null;
end $$;

create or replace function public.create_notification_transaction(p_event_id uuid,p_account_id uuid,p_category_id uuid,p_allow_duplicate boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare owner_id uuid := auth.uid(); event public.notification_events%rowtype; account public.accounts%rowtype; entry_id uuid; direction text; debit numeric; event_date date;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_allow_duplicate is null then raise exception 'Invalid duplicate decision' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null for update;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.matched_transaction_id is not null then raise exception 'Notification already linked' using errcode='22023'; end if;
 select * into account from public.accounts where id=p_account_id and user_id=owner_id and is_active for share;
 if not found or (account.currency<>coalesce(event.equivalent_currency,event.currency)
     and not (event.rate_bank is not null and account.currency=event.currency)) then raise exception 'Account unavailable or currency differs' using errcode='22023'; end if;
 debit:=case when account.currency=event.currency then event.amount else event.equivalent_amount end;
 direction:=case when event.kind in ('credit','account_credit') then 'income' else 'expense' end;
 if not exists(select 1 from public.categories where id=p_category_id and user_id=owner_id and kind=direction) then
   raise exception 'Invalid category' using errcode='22023';
 end if;
 event_date:=(event.occurred_at at time zone 'Asia/Yerevan')::date;
 -- Similar transactions are only a warning; the user decides whether to create another.
 if not p_allow_duplicate and exists(select 1 from public.transactions t
   where t.user_id=owner_id and t.account_id=account.id and t.transaction_type=direction
     and ((t.currency=event.currency and t.amount=event.amount)
       or (event.equivalent_amount is not null and t.account_amount=debit))
     and t.transaction_date between event_date-1 and event_date+1) then
   raise exception 'Possible duplicate transaction' using errcode='P0001';
 end if;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,account.id,p_category_id,direction,event_date,event.amount,event.currency,debit,account.currency,event.merchant,'notification','confirmed') returning id into entry_id;
 update public.notification_events set matched_transaction_id=entry_id where id=event.id and user_id=owner_id;
 return entry_id;
end $$;

create or replace function public.notification_match_candidates(p_event_id uuid)
returns table(id uuid, transaction_date date, description text, account_name text,
              amount text, currency text, account_amount text, account_currency text,
              updated_at timestamptz, exact_amount boolean)
language sql stable security invoker set search_path='' as $$
  select t.id,t.transaction_date,coalesce(nullif(t.merchant_name,''),t.raw_description),a.name,
         t.amount::text,t.currency,t.account_amount::text,t.account_currency,t.updated_at,
         ((t.currency=n.currency and t.amount=n.amount)
          or (t.account_currency=n.currency and t.account_amount=n.amount)
          or (n.rate_bank is null and n.equivalent_amount is not null
            and t.account_currency=n.equivalent_currency and t.account_amount=n.equivalent_amount)) as exact_amount
  from public.notification_events n
  join public.transactions t on t.user_id=n.user_id and t.source in ('statement','notification','manual')
    and t.status='confirmed'
    and t.transaction_type=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
    and (n.currency in (t.currency,t.account_currency) or n.equivalent_currency=t.account_currency)
    and t.transaction_date=(n.occurred_at at time zone 'Asia/Yerevan')::date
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
      or (event.currency not in (posting.currency,posting.account_currency)
          and event.equivalent_currency is distinct from posting.account_currency)
      or posting.transaction_date<>(event.occurred_at at time zone 'Asia/Yerevan')::date
  ) then
    raise exception 'Notification match changed or is ineligible' using errcode='22023';
  end if;
  update public.notification_events set matched_transaction_id=p_transaction_id
    where id=event.id;
end;
$$;
