-- Normalize the persisted ACBA transaction entities, not only their UI labels.
create function private.clean_acba_text(p_value text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select nullif(
    btrim(
      regexp_replace(
        regexp_replace(coalesce(p_value, ''), '[[:space:]]+', ' ', 'g'),
        '[[:space:]]*,+[[:space:]]*$',
        ''
      )
    ),
    ''
  );
$$;

-- import_items feed the ACBA Gemini candidate list and are copied into
-- transactions on confirmation. Keep raw_data intact as the original bank row.
update public.import_items i
set merchant_name = left(
      private.clean_acba_text(
        coalesce(nullif(i.raw_data->>'_cashradar_merchant', ''), i.raw_data->>'AD', i.raw_description)
      ),
      500
    ),
    raw_description = private.clean_acba_text(i.raw_description)
from public.import_batches b
where b.id = i.batch_id
  and b.user_id = i.user_id
  and b.format = 'acba_xlsx_v1'
  and (
    i.merchant_name is distinct from private.clean_acba_text(
      coalesce(nullif(i.raw_data->>'_cashradar_merchant', ''), i.raw_data->>'AD', i.raw_description)
    )
    or i.raw_description is distinct from private.clean_acba_text(i.raw_description)
  );

-- Clean previously confirmed ACBA operations. Leave transfer-linked entries
-- untouched because the transfer guard requires unlinking them before edits.
update public.transactions t
set merchant_name = left(private.clean_acba_text(coalesce(nullif(t.merchant_name, ''), t.raw_description)), 500),
    raw_description = private.clean_acba_text(t.raw_description)
from public.import_batches b
where b.id = t.import_batch_id
  and b.user_id = t.user_id
  and b.format = 'acba_xlsx_v1'
  and not exists (
    select 1
    from public.transfer_groups g
    where g.user_id = t.user_id
      and t.id in (g.debit_id, g.credit_id, g.fee_id)
  )
  and (
    t.merchant_name is distinct from private.clean_acba_text(coalesce(nullif(t.merchant_name, ''), t.raw_description))
    or t.raw_description is distinct from private.clean_acba_text(t.raw_description)
  );

drop function private.clean_acba_text(text);
