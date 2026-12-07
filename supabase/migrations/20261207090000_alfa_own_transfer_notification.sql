alter table public.notification_events add column target_last4 text check (target_last4 is null or target_last4 ~ '^[0-9]{4}$');
alter table public.notification_events drop constraint notification_events_kind_check;
alter table public.notification_events add constraint notification_events_kind_check check(kind in ('purchase','credit','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit','own_transfer','own_accounts'));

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
 if v_time_source is null or v_time_source not in ('bank','notification') or (v_source in ('wallet','alfa') and v_time_source<>'notification') or (v_source='ameria' and v_time_source<>'bank') or (v_source='acba' and ((v_kind in ('purchase','card_transfer','account_debit','account_credit') and v_time_source<>'notification') or (v_kind in ('pre_purchase','pre_purchase_completion') and v_time_source<>'bank'))) or v_key is null or v_key !~ '^[0-9a-f]{64}$' or v_card is null or (v_card !~ '^[0-9]{4}$' and not (v_source='alfa' and v_card=''))
 or v_currency is null or v_currency not in ('AMD','RUB','USD','EUR')
 or v_merchant is null or length(v_merchant) not between 2 and 120 or v_merchant ~ '[[:cntrl:]]' or length(regexp_replace(v_merchant,'[^0-9]','','g')) >= 4 or v_merchant ~* '(https?://|www\.|@|(^|[^[:alpha:]])otp([^[:alpha:]]|$)|one.time|pass(word|code)|verification|authentication|security.code|подтверждени[ея]|вход в (аккаунт|приложение)|(^|[^[:alpha:]])code([^[:alpha:]]|$)|парол|(^|[^[:alpha:]])код([^[:alpha:]]|$))'
 or v_source is null or v_kind is null or not ((v_source='wallet' and v_kind='purchase') or (v_source='alfa' and v_kind in ('credit','own_transfer','own_accounts')) or (v_source='ameria' and v_kind in ('purchase','credit','pre_purchase')) or (v_source='acba' and v_kind in ('purchase','pre_purchase','pre_purchase_completion','card_transfer','account_debit','account_credit')))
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
revoke all on function public.notification_suggested_account(uuid) from public,anon;
grant execute on function public.notification_suggested_account(uuid) to authenticated;



create or replace view public.import_duplicate_candidates with (security_invoker=true) as
select i.id as item_id, i.batch_id, 'transaction'::text as candidate_type, t.id as candidate_id,
       t.transaction_date, t.raw_description, t.source, null::integer as candidate_row, t.updated_at::text as version
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
  and t.transaction_type=i.transaction_type and t.status='confirmed'
  and t.account_currency=b.account_currency and t.account_amount=i.account_amount
  and t.transaction_date=i.transaction_date
  and ((t.source='notification' and t.currency=b.account_currency and t.amount=i.account_amount)
    or (t.currency=i.currency and t.amount=i.amount
      and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
      and coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))))
where b.status='ready'
union all
select i.id,i.batch_id,'file'::text,j.id,j.transaction_date,j.raw_description,
       'statement'::text,j.row_number,j.id::text
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
join public.import_items j on j.user_id=i.user_id and j.batch_id=i.batch_id and j.id<>i.id
  and j.transaction_type=i.transaction_type and j.currency=i.currency and j.amount=i.amount
  and j.account_amount=i.account_amount and j.transaction_date=i.transaction_date
  and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
  and coalesce(nullif(j.normalized_merchant,''),public.normalize_merchant(j.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))
where b.status='ready' and b.format='cashradar_csv_v1'
union all
select i.id,i.batch_id,'notification'::text,n.id,
       (n.occurred_at at time zone 'Asia/Yerevan')::date,n.merchant,n.source,null::integer,n.created_at::text
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id and b.status='ready'
join public.accounts a on a.id=b.account_id and a.user_id=i.user_id and a.is_active and a.account_type='card'
join public.notification_events n on n.user_id=i.user_id and n.dismissed_at is null and n.matched_transaction_id is null
  and n.kind in ('purchase','credit','card_transfer','account_debit','account_credit','own_transfer','own_accounts')
  and i.transaction_type=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
  and n.currency=b.account_currency and n.amount=i.account_amount
  and (n.occurred_at at time zone 'Asia/Yerevan')::date=i.transaction_date
  and n.card_last4 ~ '^[0-9]{4}$' and (a.statement_last4 is null or a.statement_last4=n.card_last4)
  and (n.source='wallet' or exists(select 1 from public.banks bank where bank.id=a.bank_id and bank.code=case n.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' end))
;



create or replace function public.create_notification_transfer(p_event_id uuid,p_card_id uuid,p_deposit_id uuid,p_allow_duplicate boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 owner_id uuid := auth.uid(); event public.notification_events%rowtype;
 card public.accounts%rowtype; deposit public.accounts%rowtype;
 event_date date; group_id uuid; card_entry uuid; debit_entry uuid; credit_entry uuid; expense_category uuid; income_category uuid;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_allow_duplicate is null then raise exception 'Invalid duplicate decision' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null for update;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.matched_transaction_id is not null then raise exception 'Notification already linked' using errcode='22023'; end if;
 if not ((event.source='acba' and event.kind in ('account_debit','account_credit')) or (event.source='alfa' and event.kind='own_accounts')) or p_card_id=p_deposit_id then raise exception 'Invalid transfer event' using errcode='22023'; end if;
 select * into card from public.accounts where id=p_card_id and user_id=owner_id and is_active for share;
 select * into deposit from public.accounts where id=p_deposit_id and user_id=owner_id and is_active for share;
 if card.id is null or deposit.id is null or card.bank_id is distinct from deposit.bank_id or card.currency<>event.currency or deposit.currency<>event.currency
   or (event.source='acba' and (card.account_type<>'card' or deposit.account_type<>'bank'))
   or (event.source='alfa' and (card.account_type not in ('bank','card') or deposit.account_type not in ('bank','card')))
   or not exists(select 1 from public.banks where id=card.bank_id and code=case event.source when 'alfa' then 'alfa_ru' else 'acba_am' end)
   or (card.statement_last4 is not null and card.statement_last4<>event.card_last4)
   or (event.source='alfa' and deposit.statement_last4 is not null and deposit.statement_last4<>event.target_last4) then
   raise exception 'Account unavailable or currency differs' using errcode='22023';
 end if;
 event_date := (event.occurred_at at time zone 'Asia/Yerevan')::date;
 if not p_allow_duplicate and exists(select 1 from public.transactions t
   where t.user_id=owner_id and t.account_id=card.id and t.transaction_type=case when event.kind='account_credit' then 'income' else 'expense' end
     and t.currency=event.currency and t.amount=event.amount and t.transaction_date=event_date) then
   raise exception 'Possible duplicate transaction' using errcode='P0001';
 end if;
 select id into expense_category from public.categories where user_id=owner_id and kind='expense' order by (name='Прочие расходы') desc,id limit 1;
 select id into income_category from public.categories where user_id=owner_id and kind='income' order by (name='Прочие доходы') desc,id limit 1;
 if expense_category is null or income_category is null then raise exception 'Income or expense category unavailable' using errcode='22023'; end if;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,case when event.kind<>'account_credit' then card.id else deposit.id end,expense_category,'expense',event_date,event.amount,event.currency,event.amount,event.currency,event.merchant,'notification','confirmed') returning id into debit_entry;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,case when event.kind<>'account_credit' then deposit.id else card.id end,income_category,'income',event_date,event.amount,event.currency,event.amount,event.currency,event.merchant,'notification','confirmed') returning id into credit_entry;
 group_id:=public.confirm_transfer(debit_entry,credit_entry,null);
 card_entry:=case when event.kind<>'account_credit' then debit_entry else credit_entry end;
 update public.notification_events set matched_transaction_id=card_entry where id=event.id and user_id=owner_id;
 return group_id;
end $$;
revoke all on function public.create_notification_transfer(uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.create_notification_transfer(uuid,uuid,uuid,boolean) to authenticated;


create function public.notification_suggested_target_account(p_event_id uuid) returns uuid
language plpgsql stable security definer set search_path='' as $$
declare owner_id uuid:=auth.uid(); event public.notification_events%rowtype; suggested uuid; n integer;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null and matched_transaction_id is null;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.source<>'alfa' or event.kind<>'own_accounts' then return null; end if;
 select count(*),min(a.id::text)::uuid into n,suggested from public.accounts a join public.banks b on b.id=a.bank_id
 where a.user_id=owner_id and a.is_active and a.account_type in ('bank','card') and a.currency=event.currency
   and b.code='alfa_ru' and a.statement_last4=event.target_last4;
 if n=1 then return suggested; end if;
 return null;
end $$;
revoke all on function public.notification_suggested_target_account(uuid) from public,anon;
grant execute on function public.notification_suggested_target_account(uuid) to authenticated;
