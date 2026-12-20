-- Suggestions are computed from the same rules as imports, without inventing an MCC.
create or replace function public.notification_category_suggestions()
returns table(event_id uuid, category_id uuid, category_name text, source text)
language sql stable security definer set search_path='' as $$
 select n.id, c.id, c.name, e.source
 from public.notification_events n
 cross join lateral private.evaluate_category(
   n.user_id, case when n.kind in ('credit','account_credit') then 'income' else 'expense' end,
   n.merchant, null, null
 ) e
 join public.categories c on c.id=e.category_id and c.user_id=n.user_id
   and c.kind=case when n.kind in ('credit','account_credit') then 'income' else 'expense' end
   and not c.is_internal_transfer
 where n.user_id=(select auth.uid()) and n.dismissed_at is null
   and n.matched_transaction_id is null and e.source <> 'fallback'
   and n.kind not in ('own_transfer','own_accounts','card_transfer')
   and not (n.source='acba' and n.kind in ('account_debit','account_credit'))
   and not (n.source='raiffeisen' and n.kind='credit' and n.merchant='Перевод собственных средств');
$$;
revoke all on function public.notification_category_suggestions() from public,anon;
grant execute on function public.notification_category_suggestions() to authenticated;

-- A suggestion can become stale while the form is open. Never silently save it
-- after the matching rule or the category has changed.
create or replace function public.create_notification_transaction_suggested(
 p_event_id uuid,p_account_id uuid,p_category_id uuid,p_allow_duplicate boolean default false
) returns uuid language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.notification_category_suggestions() s
   where s.event_id=p_event_id and s.category_id=p_category_id) then
   raise exception 'Category suggestion changed' using errcode='22023';
 end if;
 return public.create_notification_transaction(p_event_id,p_account_id,p_category_id,p_allow_duplicate);
end $$;
revoke all on function public.create_notification_transaction_suggested(uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.create_notification_transaction_suggested(uuid,uuid,uuid,boolean) to authenticated;
