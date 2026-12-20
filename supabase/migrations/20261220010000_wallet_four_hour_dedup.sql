-- Retain every delivery identity and its source, including repeated Wallet callbacks.
alter table public.notification_event_aliases drop constraint notification_event_aliases_event_id_key;
alter table public.notification_event_aliases add column source text;
update public.notification_event_aliases a set source=case n.source when 'wallet' then 'acba' else 'wallet' end
from public.notification_events n where n.id=a.event_id;
alter table public.notification_event_aliases alter column source set not null;
alter table public.notification_event_aliases add constraint notification_event_aliases_source_check check (source in ('wallet','acba'));

create or replace function public.ingest_notification_event(p_device_token text,p_event jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.notification_devices%rowtype; v_id uuid; v_time timestamptz; v_amount numeric;
 v_source text; v_kind text; v_merchant text; v_currency text; v_card text; v_key text; v_time_source text; v_target text;
begin
 if p_device_token is null or p_device_token !~ '^[0-9a-f]{64}$' or p_event is null or jsonb_typeof(p_event)<>'object' then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 -- Do not allow extra keys such as raw text or OTP, even from a registered device.
 if octet_length(p_event::text)>2048 or (select count(*) from jsonb_object_keys(p_event))<>(case when p_event ? 'target_last4' then 10 else 9 end)
 or exists(select 1 from jsonb_each(p_event) where jsonb_typeof(value)<>'string')
 or not p_event ?& array['event_key','source','kind','amount','currency','merchant','card_last4','occurred_at','time_source'] then
  raise exception 'Invalid notification' using errcode='22023';
 end if;
 select * into d from public.notification_devices where token_hash=encode(extensions.digest(p_device_token,'sha256'),'hex') and revoked_at is null and expires_at>now() for update;
 if not found then raise exception 'Device unavailable' using errcode='42501'; end if;
 v_key:=p_event->>'event_key'; v_source:=p_event->>'source'; v_kind:=p_event->>'kind'; v_merchant:=btrim(p_event->>'merchant'); v_currency:=p_event->>'currency'; v_card:=p_event->>'card_last4'; v_time_source:=p_event->>'time_source'; v_target:=p_event->>'target_last4';
 if v_time_source is null or v_time_source not in ('bank','notification') or (v_source in ('wallet','alfa','sber','raiffeisen') and v_time_source<>'notification') or (v_source='ameria' and v_time_source<>'bank') or (v_source='acba' and ((v_kind in ('purchase','card_transfer','account_debit','account_credit') and v_time_source<>'notification') or (v_kind in ('pre_purchase','pre_purchase_completion') and v_time_source<>'bank'))) or v_key is null or v_key !~ '^[0-9a-f]{64}$' or v_card is null or (v_card !~ '^[0-9]{4}$' and not (v_source='alfa' and v_card=''))
 or v_currency is null or v_currency not in ('AMD','RUB','USD','EUR')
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
 -- Serialize across devices so simultaneous delivery cannot race or consume a pair twice.
 perform pg_advisory_xact_lock(hashtextextended('notification-pair:' || d.user_id::text,0));
 select event_id into v_id from public.notification_event_aliases where user_id=d.user_id and event_key=v_key;
 if v_id is not null then return jsonb_build_object('id',v_id,'duplicate',true); end if;
 select id into v_id from public.notification_events where user_id=d.user_id and event_key=v_key;
 if v_id is not null then return jsonb_build_object('id',v_id,'duplicate',true); end if;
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
     insert into public.notification_event_aliases(user_id,event_key,event_id,source) values(d.user_id,v_key,v_id,v_source);
     return jsonb_build_object('id',v_id,'duplicate',true);
   end if;
 end if;
 if (select count(*) from public.notification_events where device_id=d.id and created_at>=now()-interval '1 day')>=1000 then raise exception 'Device rate limit' using errcode='54000'; end if;
 insert into public.notification_events(user_id,device_id,event_key,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source,target_last4)
 values(d.user_id,d.id,v_key,v_source,v_kind,v_amount,v_currency,v_merchant,v_card,v_time,v_time_source,v_target) returning id into v_id;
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
 if bank_code is not null and event.kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit','own_transfer','own_accounts') then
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

create or replace function public.notification_has_wallet(p_event_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.notification_events n where n.id=p_event_id and n.user_id=auth.uid()
   and n.kind='purchase' and (n.source='wallet' or (n.source='acba' and exists(
     select 1 from public.notification_event_aliases a where a.user_id=n.user_id and a.event_id=n.id and a.source='wallet'
   ))));
$$;

-- Reconcile existing unhandled notifications without touching linked, dismissed,
-- or statement-reconciled records. Preserve every event key for retry safety.
create function private.reconcile_wallet_notification_duplicates() returns void
language plpgsql security definer set search_path='' as $$
declare duplicate public.notification_events%rowtype; keeper uuid;
begin
 for duplicate in
   select n.* from public.notification_events n
   where n.source in ('wallet','acba') and n.kind='purchase'
     and n.time_source='notification' and n.dismissed_at is null
     and n.matched_transaction_id is null
     and not exists(select 1 from private.statement_notification_reconciliations r where r.notification_id=n.id)
   order by n.created_at,n.id
 loop
   -- The cursor can still contain a row removed during a previous iteration.
   if not exists(select 1 from public.notification_events where id=duplicate.id) then continue; end if;
   select min(n.id::text)::uuid into keeper
   from public.notification_events n
   where n.user_id=duplicate.user_id and n.id<>duplicate.id
     and (n.created_at,n.id)<(duplicate.created_at,duplicate.id)
     and n.source in ('wallet','acba') and n.kind='purchase' and n.time_source='notification'
     and n.dismissed_at is null and n.matched_transaction_id is null
     and not exists(select 1 from private.statement_notification_reconciliations r where r.notification_id=n.id)
     and n.amount=duplicate.amount and n.currency=duplicate.currency and n.card_last4=duplicate.card_last4
     and abs(extract(epoch from (n.occurred_at-duplicate.occurred_at))) < 14400
     and (n.source='wallet' or duplicate.source='wallet'
       or exists(select 1 from public.notification_event_aliases a where a.event_id in (n.id,duplicate.id) and a.source='wallet'))
     and public.normalize_merchant(case when n.source='acba' then regexp_replace(n.merchant,',\s*[A-Za-z]{2,3}\s*$','') else n.merchant end)
       = public.normalize_merchant(case when duplicate.source='acba' then regexp_replace(duplicate.merchant,',\s*[A-Za-z]{2,3}\s*$','') else duplicate.merchant end)
   having count(*)=1;
   if keeper is not null then
     update public.notification_event_aliases set event_id=keeper where event_id=duplicate.id;
     insert into public.notification_event_aliases(user_id,event_key,event_id,source)
       values(duplicate.user_id,duplicate.event_key,keeper,duplicate.source);
     delete from public.notification_events where id=duplicate.id;
   end if;
 end loop;
end $$;
revoke all on function private.reconcile_wallet_notification_duplicates() from public,anon,authenticated;
select private.reconcile_wallet_notification_duplicates();
