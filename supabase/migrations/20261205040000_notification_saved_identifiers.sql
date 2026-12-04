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
 if bank_code is not null and event.kind in ('purchase','pre_purchase','pre_purchase_completion') then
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
