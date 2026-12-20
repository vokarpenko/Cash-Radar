-- Consent belongs to the account and is disabled by default.
alter table public.profiles add column if not exists notification_auto_ai boolean not null default false;
grant update(notification_auto_ai) on public.profiles to authenticated;

-- Intentionally conservative: a single upper-case Latin word, without numbers,
-- punctuation or whitespace. This reduces risk but cannot identify personal names.
create or replace function private.notification_ai_candidates(p_user uuid)
returns table(group_id text, merchant text, kind text, item_count bigint)
language sql stable security definer set search_path='' as $$
 select md5(x.kind||':'||x.merchant_key), min(x.merchant), x.kind, count(*)
 from (
  select n.merchant, case when n.kind in ('credit','account_credit') then 'income' else 'expense' end kind,
         e.normalized_merchant merchant_key
  from public.notification_events n
  cross join lateral private.evaluate_category(n.user_id,
    case when n.kind in ('credit','account_credit') then 'income' else 'expense' end,
    n.merchant,null,null) e
  where n.user_id=p_user and n.dismissed_at is null and n.matched_transaction_id is null
    and exists(select 1 from public.profiles p where p.id=p_user and p.notification_auto_ai)
    and n.kind in ('purchase','pre_purchase','pre_purchase_completion','credit')
    and not (n.source='raiffeisen' and n.kind='credit' and n.merchant='Перевод собственных средств')
    and n.merchant ~ '^[A-Z]{4,35}$'
    and e.source='fallback' and e.normalized_merchant=public.normalize_merchant(n.merchant)
 ) x
 where not exists(select 1 from public.ai_merchant_rules r where r.user_id=p_user and r.kind=x.kind and r.merchant_key=x.merchant_key)
   and not exists(select 1 from public.ai_unrecognized_merchants u where u.user_id=p_user and u.kind=x.kind and u.merchant_key=x.merchant_key)
   and not exists(select 1 from public.ai_suggestions s where s.user_id=p_user and s.kind=x.kind and s.merchant_key=x.merchant_key)
 group by x.kind,x.merchant_key order by min(x.merchant),x.kind;
$$;
revoke all on function private.notification_ai_candidates(uuid) from public,anon,authenticated;
create or replace function public.ai_notification_candidates()
returns table(group_id text,merchant text,kind text,item_count bigint)
language sql stable security definer set search_path='' as $$
 select * from private.notification_ai_candidates((select auth.uid())) limit 25;
$$;
revoke all on function public.ai_notification_candidates() from public,anon;
grant execute on function public.ai_notification_candidates() to authenticated;

create or replace function public.ai_store_notification_results(p_user uuid,p_token uuid,p_results jsonb,p_model text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v jsonb; c record; v_category uuid; v_key text; v_count integer:=0; v_pending integer:=0; v_unknown integer:=0; v_missing integer:=0; v_name text;
begin
 if not exists(select 1 from private.ai_request_locks where user_id=p_user and token=p_token and expires_at>now()) then raise exception 'Request expired'; end if;
 if not exists(select 1 from public.profiles where id=p_user and notification_auto_ai) then raise exception 'AI disabled'; end if;
 if p_model not in ('gemini-4-hydrogen','gemini-3.8-flash','gemini-3.6-flash','gemini-3.5-flash-lite') then raise exception 'Invalid model'; end if;
 if jsonb_typeof(p_results)<>'array' or jsonb_array_length(p_results)>25 then raise exception 'Invalid results'; end if;
 for v in select * from jsonb_array_elements(p_results) loop
  select * into c from private.notification_ai_candidates(p_user) where group_id=v->>'groupId';
  if not found then continue; end if;
  v_key:=public.normalize_merchant(c.merchant);
  if v->>'category' in ('unknown','other') or v->>'reason'='unknown'
     or (v->>'confidence')::numeric<(select medium_confidence from private.ai_configuration where singleton) then
   insert into public.ai_unrecognized_merchants(user_id,kind,merchant_key,merchant_name,model,prompt_version)
   values(p_user,c.kind,v_key,c.merchant,p_model,'merchant-category-v1') on conflict do nothing;
   if found then v_unknown:=v_unknown+1; end if;
   continue;
  end if;
  v_name:=case v->>'category'
   when 'groceries' then 'Продукты' when 'restaurants' then 'Рестораны' when 'transport' then 'Транспорт'
   when 'taxi' then 'Такси' when 'automotive' then 'Автомобиль' when 'housing' then 'Жильё'
   when 'utilities' then 'Коммунальные услуги' when 'telecom' then 'Связь' when 'shopping' then 'Покупки'
   when 'entertainment' then 'Развлечения' when 'health' then 'Здоровье' when 'travel' then 'Путешествия'
   when 'salary' then 'Зарплата' else null end;
  select id into v_category from public.categories where user_id=p_user and kind=c.kind and name=v_name and not is_internal_transfer order by id limit 1;
  if v_category is null then
   -- Remember the checked name, so a missing local category does not cause a
   -- new provider request every time the list opens. The owner can forget it.
   insert into public.ai_unrecognized_merchants(user_id,kind,merchant_key,merchant_name,model,prompt_version)
   values(p_user,c.kind,v_key,c.merchant,p_model,'merchant-category-v1') on conflict do nothing;
   v_missing:=v_missing+1;
   continue;
  end if;
  if (v->>'confidence')::numeric>=(select high_confidence from private.ai_configuration where singleton) and (v->>'unambiguous')::boolean and v->>'reason'='clear' then
   insert into public.ai_merchant_rules(user_id,kind,merchant_key,merchant_name,category_id,confidence,model,prompt_version)
   values(p_user,c.kind,v_key,c.merchant,v_category,(v->>'confidence')::numeric,p_model,'merchant-category-v1') on conflict do nothing;
   if found then v_count:=v_count+1; end if;
  elsif (v->>'confidence')::numeric>=(select medium_confidence from private.ai_configuration where singleton) then
   insert into public.ai_suggestions(user_id,kind,merchant_key,merchant_name,category_id,confidence,model,prompt_version)
   values(p_user,c.kind,v_key,c.merchant,v_category,(v->>'confidence')::numeric,p_model,'merchant-category-v1') on conflict do nothing;
   if found then v_pending:=v_pending+1; end if;
  end if;
 end loop;
 return jsonb_build_object('rules',v_count,'suggestions',v_pending,'unrecognized',v_unknown,'missing_categories',v_missing);
end $$;
revoke all on function public.ai_store_notification_results(uuid,uuid,jsonb,text) from public,anon,authenticated;
grant execute on function public.ai_store_notification_results(uuid,uuid,jsonb,text) to service_role;
