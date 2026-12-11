-- A unique token prevents an old undo action from reversing a later dismissal.
alter table public.notification_events add column dismissal_token uuid;

create function public.dismiss_notification_with_undo(p_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  token uuid := pg_catalog.gen_random_uuid();
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  update public.notification_events
     set dismissed_at = pg_catalog.clock_timestamp(), dismissal_token = token
   where id = p_id and user_id = (select auth.uid())
     and dismissed_at is null and matched_transaction_id is null;
  if not found then return null; end if;
  return token;
end;
$$;

create function public.restore_dismissed_notification(p_id uuid, p_token uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  update public.notification_events
     set dismissed_at = null, dismissal_token = null
   where id = p_id and user_id = (select auth.uid())
     and dismissed_at is not null and matched_transaction_id is null
     and dismissal_token = p_token;
  return found;
end;
$$;

revoke all on function public.dismiss_notification_with_undo(uuid),
  public.restore_dismissed_notification(uuid,uuid) from public, anon, authenticated;
grant execute on function public.dismiss_notification_with_undo(uuid),
  public.restore_dismissed_notification(uuid,uuid) to authenticated;
