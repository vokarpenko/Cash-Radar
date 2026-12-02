-- Keep the duplicate signature over every candidate, while returning a small
-- sample for display. The item view still exposes the full candidate count.
create view public.import_duplicate_preview with (security_invoker=true) as
select d.item_id,d.batch_id,d.candidate_type,d.candidate_id,d.transaction_date,
       d.raw_description,d.source,d.candidate_row
from public.import_items i
cross join lateral (
  select d.*
  from public.import_duplicate_candidates d
  where d.batch_id=i.batch_id and d.item_id=i.id
  order by abs(d.transaction_date-i.transaction_date),d.transaction_date,d.candidate_type,d.candidate_id
  limit 5
) d;

revoke all on public.import_duplicate_preview from public,anon,authenticated;
grant select on public.import_duplicate_preview to authenticated,service_role;

create or replace view public.transaction_details with (security_invoker=true) as
select t.id,t.account_id,a.name as account_name,a.is_active as account_active,t.category_id,c.name as category_name,
 t.transaction_type,t.transaction_date,t.amount::text as amount,t.currency,t.account_amount::text as account_amount,
 t.account_currency,t.raw_description,t.source,t.status,t.created_at,t.merchant_name,t.mcc,t.categorization_source,
 (select g.id from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id) limit 1) as transfer_group_id,
 (select g.id from public.transfer_groups g where g.user_id=t.user_id and t.id=g.fee_id limit 1) as transfer_fee_group_id,
 t.updated_at::text as updated_at,t.posting_date,t.bank_operation_code,t.original_amount_known,c.is_internal_transfer
from public.transactions t join public.accounts a on a.user_id=t.user_id and a.id=t.account_id
join public.categories c on c.user_id=t.user_id and c.id=t.category_id;
