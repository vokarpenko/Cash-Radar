-- Live duplicate candidates disappear on confirmation. Read the recorded
-- links even if the linked transaction or notification was later deleted.
create function public.statement_import_matches(p_batch_id uuid)
returns table(item_id uuid, candidate_type text, description text)
language sql stable security definer set search_path = '' as $$
  select r.item_id, r.candidate_type,
         case when r.candidate_type = 'notification' then n.merchant
              else t.raw_description end
  from private.statement_notification_reconciliations r
  left join public.notification_events n
    on n.id = r.notification_id and n.user_id = r.user_id
  left join public.transactions t
    on t.id = r.transaction_id and t.user_id = r.user_id
  where r.batch_id = p_batch_id and r.user_id = (select auth.uid());
$$;

revoke all on function public.statement_import_matches(uuid) from public, anon;
grant execute on function public.statement_import_matches(uuid) to authenticated;
