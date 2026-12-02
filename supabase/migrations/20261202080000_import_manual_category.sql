-- Preserve an explicit category choice when rules are refreshed before import.
create function public.set_import_item_category(p_item_id uuid, p_category_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_batch uuid; v_type text; v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode = '42501'; end if;
 select i.batch_id into v_batch from public.import_items i
 where i.id = p_item_id and i.user_id = v_user;
 if not found then raise exception 'Import item not found' using errcode = '42501'; end if;
 select b.status into v_status from public.import_batches b
 where b.id = v_batch and b.user_id = v_user for update;
 if not found or v_status <> 'ready' then
  raise exception 'Import is not ready for editing' using errcode = '22023';
 end if;
 select i.transaction_type into v_type from public.import_items i
 where i.id = p_item_id and i.batch_id = v_batch and i.user_id = v_user;
 if not found or not exists (select 1 from public.categories c
   where c.id = p_category_id and c.user_id = v_user and c.kind = v_type) then
  raise exception 'Invalid category' using errcode = '22023';
 end if;
 update public.import_items set category_id = p_category_id, categorization_source = 'manual'
 where id = p_item_id and batch_id = v_batch and user_id = v_user;
end; $$;
revoke all on function public.set_import_item_category(uuid, uuid) from public, anon;
grant execute on function public.set_import_item_category(uuid, uuid) to authenticated;
