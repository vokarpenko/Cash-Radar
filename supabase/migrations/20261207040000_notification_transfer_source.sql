create or replace function public.create_notification_transfer(p_event_id uuid,p_card_id uuid,p_deposit_id uuid,p_allow_duplicate boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 owner_id uuid := auth.uid(); event public.notification_events%rowtype;
 card public.accounts%rowtype; deposit public.accounts%rowtype;
 event_date date; group_id uuid; card_entry uuid; debit_entry uuid; credit_entry uuid; expense_category uuid; income_category uuid;
begin
 if owner_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_allow_duplicate is null then raise exception 'Invalid duplicate decision' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('notification-create:' || owner_id::text,0));
 select * into event from public.notification_events where id=p_event_id and user_id=owner_id and dismissed_at is null for update;
 if not found then raise exception 'Notification unavailable' using errcode='42501'; end if;
 if event.matched_transaction_id is not null then raise exception 'Notification already linked' using errcode='22023'; end if;
 if event.source<>'acba' or event.kind not in ('account_debit','account_credit') or p_card_id=p_deposit_id then raise exception 'Invalid transfer event' using errcode='22023'; end if;
 select * into card from public.accounts where id=p_card_id and user_id=owner_id and is_active for share;
 select * into deposit from public.accounts where id=p_deposit_id and user_id=owner_id and is_active for share;
 if card.id is null or deposit.id is null or card.account_type<>'card' or deposit.account_type<>'bank'
   or card.bank_id is distinct from deposit.bank_id or card.currency<>event.currency or deposit.currency<>event.currency
   or not exists(select 1 from public.banks where id=card.bank_id and code='acba_am')
   or (card.statement_last4 is not null and card.statement_last4<>event.card_last4) then
   raise exception 'Account unavailable or currency differs' using errcode='22023';
 end if;
 event_date := (event.occurred_at at time zone 'Asia/Yerevan')::date;
 if not p_allow_duplicate and exists(select 1 from public.transactions t
   where t.user_id=owner_id and t.account_id=card.id and t.transaction_type=case when event.kind='account_credit' then 'income' else 'expense' end
     and t.currency=event.currency and t.amount=event.amount and t.transaction_date between event_date-1 and event_date+1) then
   raise exception 'Possible duplicate transaction' using errcode='P0001';
 end if;
 select id into expense_category from public.categories where user_id=owner_id and kind='expense' order by (name='Прочие расходы') desc,id limit 1;
 select id into income_category from public.categories where user_id=owner_id and kind='income' order by (name='Прочие доходы') desc,id limit 1;
 if expense_category is null or income_category is null then raise exception 'Income or expense category unavailable' using errcode='22023'; end if;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,case when event.kind='account_debit' then card.id else deposit.id end,expense_category,'expense',event_date,event.amount,event.currency,event.amount,event.currency,event.merchant,'notification','confirmed') returning id into debit_entry;
 insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,status)
 values(owner_id,case when event.kind='account_debit' then deposit.id else card.id end,income_category,'income',event_date,event.amount,event.currency,event.amount,event.currency,event.merchant,'notification','confirmed') returning id into credit_entry;
 group_id:=public.confirm_transfer(debit_entry,credit_entry,null);
 card_entry:=case when event.kind='account_debit' then debit_entry else credit_entry end;
 update public.notification_events set matched_transaction_id=card_entry where id=event.id and user_id=owner_id;
 return group_id;
end $$;
revoke all on function public.create_notification_transfer(uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.create_notification_transfer(uuid,uuid,uuid,boolean) to authenticated;
