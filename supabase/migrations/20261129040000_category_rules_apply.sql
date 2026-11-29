-- A manual edit changes this operation only; a reusable rule is opt-in.
create or replace function private.record_category_correction() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if old.category_id is distinct from new.category_id then
   if current_setting('cash_radar.applying_rule',true)='yes' then
     new.categorization_source:='rule';
   else
     new.categorization_source:='manual';
   end if;
 end if;
 return new;
end; $$;

create or replace function private.disable_corrected_ai_rule() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_key text; v_alias text;
begin
 if current_setting('cash_radar.applying_rule',true)='yes' then return new; end if;
 if old.category_id is distinct from new.category_id then
  v_key:=public.normalize_merchant(coalesce(nullif(new.merchant_name,''),new.raw_description));
  select public.normalize_merchant(a.canonical_name) into v_alias from public.merchant_aliases a
   where a.user_id=new.user_id and a.kind=new.transaction_type and public.normalize_merchant(a.alias)=v_key limit 1;
  update public.ai_merchant_rules set enabled=false where user_id=new.user_id and kind=new.transaction_type
   and merchant_key=coalesce(v_alias,v_key) and category_id<>new.category_id;
 end if;
 return new;
end; $$;

create function public.apply_category_rule(p_rule_id uuid,p_preview boolean default true)
returns integer language plpgsql security definer set search_path='' as $$
declare r public.category_rules%rowtype; n integer; old_flag text;
begin
 select * into r from public.category_rules where id=p_rule_id and user_id=(select auth.uid()) and enabled for share;
 if not found then raise exception 'Rule unavailable' using errcode='42501'; end if;
 if p_preview is null then raise exception 'Invalid mode' using errcode='22023'; end if;
 if p_preview then
  select count(*) into n from public.transactions t where t.user_id=r.user_id and t.transaction_type=r.kind
    and t.category_id<>r.category_id
    and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id))
    and case r.match_type when 'mcc' then t.mcc=r.pattern
      when 'merchant_exact' then public.normalize_merchant(coalesce(nullif(t.merchant_name,''),t.raw_description))=public.normalize_merchant(r.pattern)
      when 'merchant_contains' then strpos(public.normalize_merchant(coalesce(nullif(t.merchant_name,''),t.raw_description)),public.normalize_merchant(r.pattern))>0 else false end;
  return n;
 end if;
 old_flag:=current_setting('cash_radar.applying_rule',true);
 perform set_config('cash_radar.applying_rule','yes',true);
 update public.transactions t set category_id=r.category_id where t.user_id=r.user_id and t.transaction_type=r.kind
   and t.category_id<>r.category_id
   and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id))
   and case r.match_type when 'mcc' then t.mcc=r.pattern
     when 'merchant_exact' then public.normalize_merchant(coalesce(nullif(t.merchant_name,''),t.raw_description))=public.normalize_merchant(r.pattern)
     when 'merchant_contains' then strpos(public.normalize_merchant(coalesce(nullif(t.merchant_name,''),t.raw_description)),public.normalize_merchant(r.pattern))>0 else false end;
 get diagnostics n=row_count;
 perform set_config('cash_radar.applying_rule',coalesce(old_flag,''),true);
 return n;
end; $$;
revoke all on function public.apply_category_rule(uuid,boolean) from public,anon;
grant execute on function public.apply_category_rule(uuid,boolean) to authenticated;

create function public.update_transaction_with_rule(p_id uuid,p_input jsonb,p_pattern text,p_match_type text)
returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=(select auth.uid()); t public.transactions%rowtype; k text;
begin
 if u is null or p_match_type not in ('merchant_exact','merchant_contains') or p_input is null
   or length(btrim(coalesce(p_pattern,'')))>120 or length(public.normalize_merchant(p_pattern))<3 then
   raise exception 'Invalid rule' using errcode='22023';
 end if;
 select * into t from public.transactions where id=p_id and user_id=u for update;
 if not found then raise exception 'Transaction unavailable' using errcode='42501'; end if;
 k:=p_input->>'transaction_type';
 if k not in ('income','expense') then raise exception 'Invalid transaction kind' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(u::text||':category-rule',0));
 if exists(select 1 from public.category_rules where user_id=u and kind=k and match_type=p_match_type
   and public.normalize_merchant(pattern)=public.normalize_merchant(p_pattern)
   and (category_id<>(p_input->>'category_id')::uuid or not enabled)) then
   raise exception 'A conflicting rule already exists' using errcode='23505';
 end if;
 update public.transactions set account_id=(p_input->>'account_id')::uuid,category_id=(p_input->>'category_id')::uuid,
   transaction_type=k,transaction_date=(p_input->>'transaction_date')::date,amount=(p_input->>'amount')::numeric,
   currency=p_input->>'currency',account_amount=(p_input->>'account_amount')::numeric,
   account_currency=p_input->>'account_currency',raw_description=nullif(btrim(p_input->>'raw_description'),'')
 where id=p_id and user_id=u;
 if not exists(select 1 from public.category_rules where user_id=u and kind=k and match_type=p_match_type
   and public.normalize_merchant(pattern)=public.normalize_merchant(p_pattern) and enabled) then
  insert into public.category_rules(user_id,kind,match_type,pattern,category_id,priority)
  values(u,k,p_match_type,btrim(p_pattern),(p_input->>'category_id')::uuid,100);
 end if;
end; $$;
revoke all on function public.update_transaction_with_rule(uuid,jsonb,text,text) from public,anon;
grant execute on function public.update_transaction_with_rule(uuid,jsonb,text,text) to authenticated;
