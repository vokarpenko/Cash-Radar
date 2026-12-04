alter table public.accounts add column statement_last4 text
  check (statement_last4 is null or (account_type in ('bank','card') and statement_last4 ~ '^[0-9]{4}$'));
grant insert (statement_last4), update (statement_last4) on public.accounts to authenticated;
create or replace view public.account_balances with (security_invoker = true) as
select a.id, a.name, a.account_type, a.bank_id, b.name as bank_name,
       a.currency, a.initial_balance::text as initial_balance,
       (a.initial_balance + coalesce((select sum(case when t.transaction_type = 'income' then t.account_amount else -t.account_amount end)
          from public.transactions t where t.user_id = a.user_id and t.account_id = a.id), 0))::text as current_balance,
       a.is_active, a.created_at,
       exists(select 1 from public.transactions t where t.user_id = a.user_id and t.account_id = a.id) as has_transactions,
       a.statement_last4
from public.accounts a left join public.banks b on b.id = a.bank_id;

-- Failed attachment claims may be corrected after an explicit account mapping is added.
-- Never redirect an already completed or actively leased job.
create or replace function public.gmail_claim_attachment(p_user uuid,p_account uuid,p_message text,p_attachment text,p_lease uuid)
returns text language plpgsql security definer set search_path='' as $$
declare j public.gmail_import_jobs%rowtype;
begin
 if p_user is null or p_account is null or p_lease is null or coalesce(length(p_message),0) not between 1 and 256
    or p_message !~ '^[A-Za-z0-9_-]+$' or coalesce(length(p_attachment),0) not between 1 and 2048
    or p_attachment !~ '^[A-Za-z0-9_-]+$' then
  raise exception 'Invalid collector claim' using errcode='22023';
 end if;
 if not exists(select 1 from public.accounts a where a.id=p_account and a.user_id=p_user and a.is_active) then
  raise exception 'Account unavailable' using errcode='22023';
 end if;
 insert into public.gmail_import_jobs(user_id,account_id,message_id,attachment_id,status,lease_token,lease_until,attempts)
 values(p_user,p_account,p_message,p_attachment,'working',p_lease,now()+interval '3 minutes',1)
 on conflict(user_id,message_id,attachment_id) do nothing;
 select * into j from public.gmail_import_jobs where user_id=p_user and message_id=p_message and attachment_id=p_attachment for update;
 if j.account_id<>p_account and j.status<>'failed' then return 'wrong_account'; end if;
 if j.status='complete' then return case when j.account_id=p_account then 'complete' else 'wrong_account' end; end if;
 if j.lease_token=p_lease then return 'claimed'; end if;
 if j.status='working' and j.lease_until>now() then return 'busy'; end if;
 if j.status='failed' and j.updated_at>now()-interval '1 minute' then return 'busy'; end if;
 update public.gmail_import_jobs set account_id=p_account,status='working',error_code=null,lease_token=p_lease,
   lease_until=now()+interval '3 minutes',attempts=attempts+1,updated_at=now() where id=j.id;
 return 'claimed';
end $$;
