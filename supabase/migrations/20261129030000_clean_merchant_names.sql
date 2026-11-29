-- Remove the stray terminal delimiter from statement merchant display names.
-- Keep internal commas, the original transaction description, and match keys.
create function private.clean_merchant_name(p_name text) returns text
language sql immutable strict parallel safe set search_path='' as $$
 select case when length(regexp_replace(p_name, '[[:space:]]*,[[:space:]]*$', '')) >= 3
   then regexp_replace(p_name, '[[:space:]]*,[[:space:]]*$', '') else p_name end;
$$;

update public.ai_merchant_rules set merchant_name=private.clean_merchant_name(merchant_name)
 where merchant_name is distinct from private.clean_merchant_name(merchant_name);
update public.ai_suggestions set merchant_name=private.clean_merchant_name(merchant_name)
 where merchant_name is distinct from private.clean_merchant_name(merchant_name);
update public.ai_unrecognized_merchants set merchant_name=private.clean_merchant_name(merchant_name)
 where merchant_name is distinct from private.clean_merchant_name(merchant_name);

create or replace function private.ai_candidates(p_user uuid,p_batch uuid)
returns table(group_id text, merchant text, kind text, item_count bigint)
language sql stable security definer set search_path='' as $$
 select pg_catalog.md5(i.transaction_type||':'||public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))),
        min(private.clean_merchant_name(coalesce(nullif(i.merchant_name,''),i.raw_description))), i.transaction_type, count(*)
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
 order by min(private.clean_merchant_name(coalesce(nullif(i.merchant_name,''),i.raw_description))),i.transaction_type;
$$;

