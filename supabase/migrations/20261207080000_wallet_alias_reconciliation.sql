-- A paired ACBA event can be the first notification for a Wallet purchase.
-- Reveal only whether the current user's event has a Wallet counterpart.
create function public.notification_has_wallet(p_event_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.notification_events n where n.id=p_event_id and n.user_id=auth.uid()
   and n.kind='purchase' and (n.source='wallet' or (n.source='acba' and exists(
     select 1 from public.notification_event_aliases a where a.user_id=n.user_id and a.event_id=n.id
   ))));
$$;
revoke all on function public.notification_has_wallet(uuid) from public,anon;
grant execute on function public.notification_has_wallet(uuid) to authenticated,service_role;

-- Google Pay purchases may have different merchant names in bank statements.
create or replace view public.import_automatic_notification_matches with (security_invoker=true) as
select d.item_id,d.batch_id,d.candidate_type,d.candidate_id
from public.import_duplicate_candidates d
join public.import_items i on i.id=d.item_id and i.batch_id=d.batch_id
where i.duplicate_decision is null and i.commission_amount is null
 and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))>=4
 and (
   d.candidate_type='transaction' and d.source='notification' and exists (
     select 1 from public.transactions t where t.id=d.candidate_id and t.user_id=i.user_id
       and t.currency=i.currency and t.amount=i.amount
       and (
         coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))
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
