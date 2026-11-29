-- Optional Alfa Bank pattern confirmed by the account owner.
create function public.alfa_own_transfer_enabled() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.bank_own_transfer_patterns p join public.banks b on b.id=p.bank_id
  where p.user_id=(select auth.uid()) and b.code='alfa_ru' and p.pattern='Внутрибанковский перевод между счетами');
$$;
create function public.set_alfa_own_transfer_enabled(p_enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=(select auth.uid()); b uuid;
begin
 if u is null or p_enabled is null then raise exception 'Invalid request' using errcode='42501'; end if;
 select id into b from public.banks where code='alfa_ru';
 if b is null then raise exception 'Bank unavailable'; end if;
 if p_enabled then
  insert into public.bank_own_transfer_patterns(user_id,bank_id,pattern)
  values(u,b,'Внутрибанковский перевод между счетами') on conflict(user_id,bank_id,pattern) do nothing;
 else
  delete from public.bank_own_transfer_patterns where user_id=u and bank_id=b and pattern='Внутрибанковский перевод между счетами';
 end if;
end; $$;
revoke all on function public.alfa_own_transfer_enabled(), public.set_alfa_own_transfer_enabled(boolean) from public,anon;
grant execute on function public.alfa_own_transfer_enabled(), public.set_alfa_own_transfer_enabled(boolean) to authenticated;

create function public.apply_alfa_own_transfer_pattern(p_preview boolean default true) returns integer
language plpgsql security definer set search_path='' as $$
declare u uuid:=(select auth.uid()); n integer; old_flag text;
begin
 if u is null or p_preview is null or not public.alfa_own_transfer_enabled() then raise exception 'Recognition unavailable' using errcode='42501'; end if;
 if p_preview then
  select count(*) into n from public.transactions t
   join public.accounts a on a.id=t.account_id and a.user_id=t.user_id
   join public.banks b on b.id=a.bank_id and b.code='alfa_ru'
   join (select distinct on (kind) id,user_id,kind from public.categories where user_id=u and is_internal_transfer order by kind,created_at,id) c
    on c.user_id=t.user_id and c.kind=t.transaction_type
   where t.user_id=u and t.source='statement' and t.category_id<>c.id
    and strpos(public.normalize_merchant(t.raw_description),public.normalize_merchant('Внутрибанковский перевод между счетами'))>0
    and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id));
  return n;
 end if;
 old_flag:=current_setting('cash_radar.applying_rule',true);
 perform set_config('cash_radar.applying_rule','yes',true);
 update public.transactions t set category_id=c.id
 from public.accounts a join public.banks b on b.id=a.bank_id and b.code='alfa_ru',
   (select distinct on (kind) id,kind from public.categories where user_id=u and is_internal_transfer order by kind,created_at,id) c
 where t.user_id=u and a.id=t.account_id and a.user_id=t.user_id and c.kind=t.transaction_type
   and t.source='statement' and t.category_id<>c.id
   and strpos(public.normalize_merchant(t.raw_description),public.normalize_merchant('Внутрибанковский перевод между счетами'))>0
   and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id));
 get diagnostics n=row_count;
 perform set_config('cash_radar.applying_rule',coalesce(old_flag,''),true);
 return n;
end; $$;
revoke all on function public.apply_alfa_own_transfer_pattern(boolean) from public,anon;
grant execute on function public.apply_alfa_own_transfer_pattern(boolean) to authenticated;

