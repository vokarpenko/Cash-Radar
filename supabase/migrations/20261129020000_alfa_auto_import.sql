create or replace function private.ai_candidates(p_user uuid,p_batch uuid)
returns table(group_id text, merchant text, kind text, item_count bigint)
language sql stable security definer set search_path='' as $$
 select pg_catalog.md5(i.transaction_type||':'||public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))),
        min(coalesce(nullif(i.merchant_name,''),i.raw_description)), i.transaction_type, count(*)
 from public.import_items i join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
 cross join lateral private.evaluate_category(i.user_id,i.transaction_type,coalesce(nullif(i.merchant_name,''),i.raw_description),i.mcc,i.category_id) e
 where i.user_id=p_user and i.batch_id=p_batch and b.status in ('ready','completed')
   and b.format in ('acba_xlsx_v1','ameria_xlsx_v1','alfa_xlsx_v1') and i.categorization_source='fallback'
   and i.duplicate_decision is distinct from 'skip' and e.source='fallback'
   and e.normalized_merchant=public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))
   and length(public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description)))>=3
   and not exists(select 1 from public.ai_merchant_rules r where r.user_id=i.user_id and r.kind=i.transaction_type and r.merchant_key=e.normalized_merchant)
   and not exists(select 1 from public.ai_unrecognized_merchants u where u.user_id=i.user_id and u.kind=i.transaction_type and u.merchant_key=e.normalized_merchant)
   and not exists(select 1 from public.ai_suggestions s where s.user_id=i.user_id and s.kind=i.transaction_type and s.merchant_key=e.normalized_merchant)
 group by i.transaction_type,public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))
 order by min(coalesce(nullif(i.merchant_name,''),i.raw_description)),i.transaction_type;
$$;

-- These entry points are exclusively for the trusted Gmail collector. A live
-- lease binds the requested import to the configured user and bank account.
create function public.gmail_alfa_check(p_user uuid, p_account uuid, p_batch uuid,
  p_message text, p_attachment text, p_lease uuid, p_confirm boolean default false)
returns text language plpgsql security definer set search_path='' as $$
declare b public.import_batches%rowtype; old_sub text;
begin
 perform 1 from public.gmail_import_jobs j where j.user_id=p_user and j.account_id=p_account
   and j.message_id=p_message and j.attachment_id=p_attachment and j.status='working'
   and j.lease_token=p_lease and j.lease_until>now() for update;
 if not found then return 'lease_expired'; end if;
 select * into b from public.import_batches where id=p_batch and user_id=p_user
   and account_id=p_account and format='alfa_xlsx_v1' for update;
 if not found then return 'wrong_format'; end if;
 if b.status='completed' then return 'completed'; end if;
 if b.status<>'ready' or b.row_count<1 or b.error_count<>0 then return 'not_ready'; end if;
 perform 1 from public.accounts where id=p_account and user_id=p_user and is_active
   and currency=b.account_currency for update;
 if not found then return 'account_unavailable'; end if;
 -- Skip only a single, exact statement match with the same bank operation
 -- identifier. Similarity alone can represent a second legitimate purchase.
 update public.import_items i set duplicate_decision='skip', duplicate_signature=d.candidate_signature
 from public.import_item_details d, public.import_duplicate_candidates c, public.transactions t
 where i.batch_id=b.id and i.user_id=p_user and i.id=d.id and d.candidate_count=1
   and i.duplicate_decision is null and i.bank_operation_code is not null
   and c.item_id=i.id and c.candidate_type='transaction' and t.id=c.candidate_id
   and t.source='statement' and t.bank_operation_code=i.bank_operation_code
   and t.transaction_date=i.transaction_date and t.posting_date=i.posting_date
   and t.amount=i.amount and t.account_amount=i.account_amount and t.currency=i.currency
   and (select count(*) from public.transactions x where x.user_id=i.user_id and x.account_id=b.account_id
        and x.bank_operation_code=i.bank_operation_code)=1
   and (select count(*) from public.import_items x where x.user_id=i.user_id and x.batch_id=i.batch_id
        and x.bank_operation_code=i.bank_operation_code)=1;
 -- Bank identifiers can reveal overlaps even when the description changed.
 if exists(select 1 from public.import_items i
   join public.import_item_details d on d.id=i.id
   join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
     and t.bank_operation_code=i.bank_operation_code
   where i.batch_id=b.id and i.user_id=p_user and i.bank_operation_code is not null
     and d.candidate_count=0) then return 'review_duplicates'; end if;
 if exists(select 1 from public.import_items i join public.import_items other
   on other.batch_id=i.batch_id and other.user_id=i.user_id and other.id<>i.id
   and other.bank_operation_code=i.bank_operation_code
   where i.batch_id=b.id and i.user_id=p_user and i.bank_operation_code is not null
     and not exists(select 1 from public.import_duplicate_candidates d where d.item_id=i.id))
   then return 'review_duplicates'; end if;
 if exists(select 1 from public.import_item_details d join public.import_items i on i.id=d.id
   where i.batch_id=b.id and i.user_id=p_user and
   ((d.candidate_count>0 and (d.duplicate_decision is null or d.duplicate_signature is distinct from d.candidate_signature))
   or (d.candidate_count=0 and d.duplicate_decision is not null))) then return 'review_duplicates'; end if;
 if p_confirm then
   old_sub:=current_setting('request.jwt.claim.sub',true);
   perform set_config('request.jwt.claim.sub',p_user::text,true);
   perform public.confirm_statement_import(p_batch);
   perform set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
   return 'completed';
 end if;
 return 'ready';
end; $$;
revoke all on function public.gmail_alfa_check(uuid,uuid,uuid,text,text,uuid,boolean) from public,anon,authenticated;
grant execute on function public.gmail_alfa_check(uuid,uuid,uuid,text,text,uuid,boolean) to service_role;

create function public.gmail_alfa_ai_candidates(p_user uuid,p_batch uuid)
returns table(group_id text,merchant text,kind text,item_count bigint)
language sql stable security definer set search_path='' as $$
 select c.* from private.ai_candidates(p_user,p_batch) c
 join public.import_batches b on b.id=p_batch and b.user_id=p_user
 where b.format='alfa_xlsx_v1' and b.status='ready';
$$;
revoke all on function public.gmail_alfa_ai_candidates(uuid,uuid) from public,anon,authenticated;
grant execute on function public.gmail_alfa_ai_candidates(uuid,uuid) to service_role;

