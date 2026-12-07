-- Keep exact-date reconciliation efficient for long account histories.
create index if not exists notification_reconciliation_lookup_idx on public.notification_events(user_id,currency,amount,occurred_at)
 where dismissed_at is null and matched_transaction_id is null;
create index if not exists transaction_reconciliation_lookup_idx on public.transactions(user_id,account_id,transaction_date,transaction_type,account_currency,account_amount)
 where status='confirmed';

-- Dates must match exactly; compare notification amounts in account currency.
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
  and n.kind in ('purchase','credit','card_transfer','account_debit','account_credit')
  and i.transaction_type=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
  and n.currency=b.account_currency and n.amount=i.account_amount
  and (n.occurred_at at time zone 'Asia/Yerevan')::date=i.transaction_date
  and n.card_last4 ~ '^[0-9]{4}$' and (a.statement_last4 is null or a.statement_last4=n.card_last4)
  and (n.source='wallet' or exists(select 1 from public.banks bank where bank.id=a.bank_id and bank.code=case n.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' end))
;

-- Both sides must have exactly one possible counterpart; fees require review.
create view public.import_automatic_notification_matches with (security_invoker=true) as
select d.item_id,d.batch_id,d.candidate_type,d.candidate_id
from public.import_duplicate_candidates d
join public.import_items i on i.id=d.item_id and i.batch_id=d.batch_id
where i.duplicate_decision is null and i.commission_amount is null
 and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))>=4
 and (
   d.candidate_type='transaction' and d.source='notification' and exists (
     select 1 from public.transactions t where t.id=d.candidate_id and t.user_id=i.user_id
       and t.currency=i.currency and t.amount=i.amount
       and coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))
   or d.candidate_type='notification' and exists (
     select 1 from public.notification_events n
       join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
       join public.accounts a on a.id=b.account_id and a.user_id=i.user_id
     where n.id=d.candidate_id and n.user_id=i.user_id and a.statement_last4=n.card_last4
       and 1=(select count(*) from public.accounts other left join public.banks bank on bank.id=other.bank_id
         where other.user_id=i.user_id and other.is_active and other.account_type='card' and other.currency=n.currency and other.statement_last4=n.card_last4
           and (n.source='wallet' or bank.code=case n.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' end))
       and n.currency=i.currency and n.amount=i.amount
       and public.normalize_merchant(n.merchant)=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))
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
revoke all on public.import_automatic_notification_matches from public,anon,authenticated;
grant select on public.import_automatic_notification_matches to authenticated,service_role;

create or replace view public.import_item_details with (security_invoker=true) as
select i.id, i.batch_id, i.row_number, i.transaction_date, i.transaction_type,
       i.amount::text as amount, i.currency, i.account_amount::text as account_amount,
       i.category_id, c.name as category_name, i.raw_description, i.commission_amount::text as commission_amount,
       i.duplicate_decision,
       (select count(*)::integer from public.import_duplicate_candidates d where d.item_id=i.id) as candidate_count,
       (select md5(string_agg(d.candidate_type || ':' || d.candidate_id::text || ':' || d.version, ',' order by d.candidate_type,d.candidate_id))
        from public.import_duplicate_candidates d where d.item_id=i.id) as candidate_signature,
       i.duplicate_signature, i.merchant_name, i.mcc, i.categorization_source, i.posting_date, i.bank_operation_code, i.original_amount_known,
       (select m.candidate_type from public.import_automatic_notification_matches m where m.item_id=i.id) as automatic_notification_match
from public.import_items i join public.categories c on c.id=i.category_id and c.user_id=i.user_id;

create table private.statement_notification_reconciliations (
 item_id uuid primary key references public.import_items(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 batch_id uuid not null references public.import_batches(id) on delete cascade,
 candidate_type text not null check(candidate_type in ('transaction','notification')),
 notification_id uuid references public.notification_events(id) on delete set null,
 transaction_id uuid references public.transactions(id) on delete set null,
 created_at timestamptz not null default now()
);
revoke all on private.statement_notification_reconciliations from public,anon,authenticated;

create or replace function public.confirm_statement_import(p_batch_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare owner_id uuid:=auth.uid(); batch public.import_batches%rowtype; n integer; result jsonb; matched integer;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-pair:' || owner_id::text,0));
 select * into batch from public.import_batches where id=p_batch_id and user_id=owner_id for update;
 if not found then raise exception 'Import not found' using errcode='42501'; end if;
 if batch.status='completed' then return public.confirm_statement_import_unchecked(p_batch_id); end if;
 if batch.status<>'ready' or batch.row_count<1 or batch.error_count<>0 then raise exception 'Import is not ready' using errcode='22023'; end if;
 perform 1 from public.accounts where id=batch.account_id and user_id=owner_id and currency=batch.account_currency and is_active for update;
 if not found then raise exception 'Account unavailable or currency changed' using errcode='22023'; end if;
 n:=private.refresh_statement_categories(owner_id,p_batch_id);
 if n>0 then return jsonb_build_object('review_required',true,'changed_count',n); end if;
 -- Re-read and lock candidate records immediately before deciding.
 perform t.id from public.transactions t where t.user_id=owner_id and t.id in
  (select candidate_id from public.import_duplicate_candidates where batch_id=p_batch_id and candidate_type='transaction') order by t.id for update;
 perform n.id from public.notification_events n where n.user_id=owner_id and n.id in
  (select candidate_id from public.import_duplicate_candidates where batch_id=p_batch_id and candidate_type='notification') order by n.id for update;
 insert into private.statement_notification_reconciliations(item_id,user_id,batch_id,candidate_type,transaction_id,notification_id)
 select m.item_id,owner_id,p_batch_id,m.candidate_type,
   case when m.candidate_type='transaction' then m.candidate_id end,
   case when m.candidate_type='notification' then m.candidate_id end
 from public.import_automatic_notification_matches m where m.batch_id=p_batch_id;
 get diagnostics matched=row_count;
 update public.import_items i set duplicate_decision=case when m.candidate_type='transaction' then 'skip' else 'keep' end,
   duplicate_signature=d.candidate_signature
 from private.statement_notification_reconciliations m,public.import_item_details d
 where m.batch_id=p_batch_id and m.item_id=i.id and d.id=i.id and i.user_id=owner_id;
 result:=public.confirm_statement_import_unchecked(p_batch_id);
 -- A pending notification points at the newly imported row; match only once.
 update private.statement_notification_reconciliations m set transaction_id=(
   select t.id from public.transactions t join public.import_items i on i.id=m.item_id
   where t.user_id=owner_id and t.import_batch_id=p_batch_id and t.source='statement'
     and t.transaction_date=i.transaction_date and t.transaction_type=i.transaction_type
     and t.account_amount=i.account_amount and t.amount=i.amount and t.currency=i.currency
     and t.raw_description is not distinct from i.raw_description
   limit 1)
 where m.batch_id=p_batch_id and m.candidate_type='notification';
 if exists(select 1 from private.statement_notification_reconciliations m where m.batch_id=p_batch_id and m.transaction_id is null) then
   raise exception 'Notification reconciliation failed' using errcode='22023';
 end if;
 update public.notification_events n set matched_transaction_id=m.transaction_id
 from private.statement_notification_reconciliations m where m.batch_id=p_batch_id and m.notification_id=n.id and n.user_id=owner_id and n.matched_transaction_id is null;
 perform private.auto_link_transfers(owner_id);
 return result || jsonb_build_object('notification_matched_count',matched);
end $$;
