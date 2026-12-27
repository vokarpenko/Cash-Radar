-- CSV times are local to the bank, with minute precision. Never substitute
-- the upload timestamp for a missing operation time in an older statement.
alter table public.import_items add column statement_time time generated always as (
 case when raw_data->>'operation_time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
 then make_time(left(raw_data->>'operation_time',2)::int,right(raw_data->>'operation_time',2)::int,0) end
) stored;
alter table public.transactions add column statement_time time;
create index import_item_times_idx on public.import_items
 (batch_id,transaction_date,transaction_type,account_amount,statement_time,row_number)
 where statement_time is not null;

create view public.import_transaction_candidates with (security_invoker=true) as
select i.id as item_id, i.batch_id, 'transaction'::text as candidate_type, t.id as candidate_id,
       t.transaction_date, t.raw_description, t.source, null::integer as candidate_row, t.updated_at::text as version,
       timing.posted_at is not null as auto_skip
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id and b.status='ready'
join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
  and t.transaction_type=i.transaction_type and t.status='confirmed'
  and t.account_currency=b.account_currency and t.account_amount=i.account_amount
  and t.transaction_date=i.transaction_date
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
    (t.source='notification' and t.currency=b.account_currency and t.amount=i.account_amount)
    or (t.currency=i.currency and t.amount=i.amount
      and length(coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description))) >= 4
      and coalesce(nullif(t.normalized_merchant,''),public.normalize_merchant(t.raw_description))=coalesce(nullif(i.normalized_merchant,''),public.normalize_merchant(i.raw_description)))
  end;
revoke all on public.import_transaction_candidates from public,anon,authenticated;
grant select on public.import_transaction_candidates to authenticated,service_role;

-- Compare only with rows that will actually be kept. For example, with
-- 08:00, 13:00 and 18:00 the middle duplicate cannot suppress the last row.
create function private.raiffeisen_file_anchor(item public.import_items) returns uuid
language plpgsql stable security invoker set search_path='' as $$
declare prior record; anchor_id uuid; anchor_time time;
begin
 for prior in
  select j.id,j.statement_time,j.duplicate_decision from public.import_items j
  where j.batch_id=item.batch_id and j.user_id=item.user_id
    and j.transaction_date=item.transaction_date and j.transaction_type=item.transaction_type
    and j.account_amount=item.account_amount
    and j.statement_time is not null and (j.statement_time,j.row_number)<(item.statement_time,item.row_number)
    and j.duplicate_decision is distinct from 'skip'
  order by j.statement_time,j.row_number
 loop
  if prior.duplicate_decision='keep' or (
     (anchor_time is null or prior.statement_time-anchor_time>interval '6 hours')
     and not exists(select 1 from public.import_transaction_candidates d where d.item_id=prior.id and d.auto_skip)
  ) then
   anchor_id:=prior.id;
   anchor_time:=prior.statement_time;
  end if;
 end loop;
 if item.statement_time-anchor_time<=interval '6 hours' then return anchor_id; end if;
 return null;
end;
$$;
revoke all on function private.raiffeisen_file_anchor(public.import_items) from public,anon;
grant execute on function private.raiffeisen_file_anchor(public.import_items) to authenticated,service_role;

create or replace view public.import_duplicate_candidates with (security_invoker=true) as
select * from public.import_transaction_candidates
union all
select i.id,i.batch_id,'file'::text,j.id,j.transaction_date,j.raw_description,
       'statement'::text,j.row_number,j.id::text,true
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
cross join lateral (
 select case when b.status='ready' and b.format='raiffeisen_csv_v1' and i.statement_time is not null
   then private.raiffeisen_file_anchor(i) end as id offset 0
) anchor
join public.import_items j on j.id=anchor.id and j.batch_id=i.batch_id and j.user_id=i.user_id
where b.status='ready' and b.format='raiffeisen_csv_v1'
union all
select i.id,i.batch_id,'file'::text,j.id,j.transaction_date,j.raw_description,
       'statement'::text,j.row_number,j.id::text,false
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
       (n.occurred_at at time zone 'Asia/Yerevan')::date,n.merchant,n.source,null::integer,n.created_at::text,false
from public.import_items i
join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id and b.status='ready'
join public.accounts a on a.id=b.account_id and a.user_id=i.user_id and a.is_active and a.account_type in ('bank','card')
join public.notification_events n on n.user_id=i.user_id and n.dismissed_at is null and n.matched_transaction_id is null
  and n.kind in ('purchase','credit','card_transfer','account_debit','account_credit','own_transfer','own_accounts')
  and i.transaction_type=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
  and n.currency=b.account_currency and n.amount=i.account_amount
  and (n.occurred_at at time zone 'Asia/Yerevan')::date=i.transaction_date
  and (b.format<>'raiffeisen_csv_v1' or i.statement_time is null
       or (n.occurred_at at time zone 'Europe/Moscow')::date=i.transaction_date
          and date_trunc('minute',n.occurred_at at time zone 'Europe/Moscow')::time - i.statement_time
              between interval '-6 hours' and interval '6 hours')
  and n.card_last4 ~ '^[0-9]{4}$' and (a.statement_last4 is null or a.statement_last4=n.card_last4)
  and (n.source='wallet' or exists(select 1 from public.banks bank where bank.id=a.bank_id and bank.code=case n.source when 'acba' then 'acba_am' when 'ameria' then 'ameria_am' when 'alfa' then 'alfa_ru' when 'sber' then 'sber_ru' when 'raiffeisen' then 'raiffeisen_ru' end))
;

-- Expose the effective decision in previews without persisting a stale skip.
-- A user can still explicitly keep the row using resolve_import_duplicate.
create or replace view public.import_item_details with (security_invoker=true) as
select i.id, i.batch_id, i.row_number, i.transaction_date, i.transaction_type,
       i.amount::text as amount, i.currency, i.account_amount::text as account_amount,
       i.category_id, c.name as category_name, i.raw_description, i.commission_amount::text as commission_amount,
       coalesce(i.duplicate_decision,case when candidates.auto_skip then 'skip' end) as duplicate_decision,
       candidates.candidate_count, candidates.candidate_signature,
       case when i.duplicate_decision is null and candidates.auto_skip then candidates.candidate_signature
            else i.duplicate_signature end as duplicate_signature,
       i.merchant_name, i.mcc, i.categorization_source, i.posting_date, i.bank_operation_code, i.original_amount_known,
       (select m.candidate_type from public.import_automatic_notification_matches m where m.item_id=i.id) as automatic_notification_match
from public.import_items i join public.categories c on c.id=i.category_id and c.user_id=i.user_id
cross join lateral (
 select count(*)::integer as candidate_count, bool_or(d.auto_skip) as auto_skip,
        md5(string_agg(d.candidate_type || ':' || d.candidate_id::text || ':' || d.version, ',' order by d.candidate_type,d.candidate_id)) as candidate_signature
 from public.import_duplicate_candidates d where d.item_id=i.id and d.batch_id=i.batch_id
) candidates;

create or replace function public.confirm_statement_import_unchecked(p_batch_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_batch public.import_batches%rowtype; v_count integer; v_fees integer; v_skipped integer;
begin
 select * into v_batch from public.import_batches where id=p_batch_id and user_id=(select auth.uid()) for update;
 if not found then raise exception 'Import not found' using errcode='42501'; end if;
 if v_batch.status='completed' then return jsonb_build_object('imported_count',v_batch.imported_count,'duplicate_count',v_batch.duplicate_count,'already_confirmed',true); end if;
 if v_batch.status<>'ready' or v_batch.row_count<1 or v_batch.error_count<>0 then raise exception 'Import is not ready' using errcode='22023'; end if;
 perform 1 from public.accounts where id=v_batch.account_id and user_id=v_batch.user_id and currency=v_batch.account_currency and is_active for update;
 if not found then raise exception 'Account unavailable or currency changed' using errcode='22023'; end if;
 -- Materialize only current automatic skips. Explicit decisions still have
 -- to pass the original signature check, including after a candidate changes.
 if v_batch.format='raiffeisen_csv_v1' then
  update public.import_items i set duplicate_decision='skip',duplicate_signature=d.candidate_signature
  from public.import_item_details d
  where i.batch_id=v_batch.id and i.user_id=v_batch.user_id and i.id=d.id
    and i.duplicate_decision is null and d.duplicate_decision='skip';
 end if;
 if exists(select 1 from public.import_item_details d join public.import_items i on i.id=d.id where i.batch_id=v_batch.id and i.user_id=v_batch.user_id
   and ((d.candidate_count>0 and (d.duplicate_decision is null or d.duplicate_signature is distinct from d.candidate_signature))
        or (d.candidate_count=0 and d.duplicate_decision is not null))) then
   raise exception 'Potential duplicates require review' using errcode='22023';
 end if;
 insert into public.deduplication_decisions(user_id,batch_id,item_id,decision,candidate_count)
 select i.user_id,i.batch_id,i.id,i.duplicate_decision,d.candidate_count from public.import_items i
 join public.import_item_details d on d.id=i.id where i.batch_id=v_batch.id and i.user_id=v_batch.user_id and d.candidate_count>0;
 select count(*) into v_skipped from public.import_items where batch_id=v_batch.id and user_id=v_batch.user_id and duplicate_decision='skip';
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status,import_batch_id,merchant_name,mcc,categorization_source,normalized_merchant,posting_date,bank_operation_code,original_amount_known,statement_time)
 select i.user_id,v_batch.account_id,i.category_id,i.transaction_type,i.transaction_date,i.amount,i.currency,i.account_amount,v_batch.account_currency,i.raw_description,'statement','confirmed',v_batch.id,i.merchant_name,i.mcc,i.categorization_source,i.normalized_merchant,i.posting_date,i.bank_operation_code,i.original_amount_known,
   case when v_batch.format='raiffeisen_csv_v1' then i.statement_time end
 from public.import_items i where i.batch_id=v_batch.id and i.user_id=v_batch.user_id and i.duplicate_decision is distinct from 'skip' order by i.row_number;
 get diagnostics v_count=row_count;
 if v_count <> v_batch.row_count-v_skipped then raise exception 'Import row count mismatch' using errcode='22023'; end if;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status,import_batch_id)
 select i.user_id,v_batch.account_id,i.commission_category_id,'expense',i.transaction_date,i.commission_amount,v_batch.account_currency,i.commission_amount,v_batch.account_currency,
   left('Комиссия: ' || coalesce(i.raw_description,''),500),'statement','confirmed',v_batch.id
 from public.import_items i where i.batch_id=v_batch.id and i.user_id=v_batch.user_id and i.commission_amount is not null and i.duplicate_decision is distinct from 'skip' order by i.row_number;
 get diagnostics v_fees=row_count; v_count:=v_count+v_fees;
 update public.import_batches set status='completed',imported_count=v_count,duplicate_count=v_skipped,confirmed_at=now() where id=v_batch.id;
 return jsonb_build_object('imported_count',v_count,'duplicate_count',v_skipped,'already_confirmed',false);
end;
$$;
