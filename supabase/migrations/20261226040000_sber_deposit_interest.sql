create function private.is_sber_interest(description text) returns boolean
language sql immutable set search_path='' as $$
 select coalesce(description,'') ~* '(^|[[:space:][:punct:]])(процент|капитализац|проц[.]|interest|(начисление|зачисление|причисление|выплата|уплата)[[:space:]]*%)';
$$;
revoke all on function private.is_sber_interest(text) from public,anon,authenticated;

-- Run after the general categorizer, including on preview refresh.
create or replace function private.categorize_sber_own_transfer() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid;
begin
 if (tg_op='UPDATE' and old.categorization_source='manual')
    or not (coalesce(new.raw_data->>'statement_kind','')='deposit'
      or coalesce(new.raw_description,'') ~* 'SBERBANK[[:space:]]+ONL@IN[[:space:]]+(VKLAD[[:space:]]*-[[:space:]]*KARTA|KARTA[[:space:]]*-[[:space:]]*VKLAD)([^[:alnum:]]|$)') then
  return new;
 end if;
 if not exists (
  select 1 from public.import_batches b join public.banks bank on bank.id=b.bank_id
  where b.id=new.batch_id and b.user_id=new.user_id and b.format='sber_pdf_v1' and bank.code='sber_ru'
 ) then return new; end if;

 if new.transaction_type='income' and new.raw_data->>'statement_kind'='deposit'
    and private.is_sber_interest(new.raw_description) then
  -- Create this category only for users importing interest. Serialize
  -- concurrent previews, since category names need not be unique.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('sber-interest:'||new.user_id::text,0));
  select c.id into target from public.categories c
  where c.user_id=new.user_id and c.kind='income' and not c.is_internal_transfer
    and lower(btrim(c.name)) in (lower('Проценты по вкладам'),lower('Проценты по вкладу'),lower('Проценты'))
  order by (lower(btrim(c.name))=lower('Проценты по вкладам')) desc,c.created_at,c.id limit 1;
  if target is null then
   insert into public.categories(user_id,name,kind) values(new.user_id,'Проценты по вкладам','income')
   returning id into target;
  end if;
 else
  select c.id into target from public.categories c
  where c.user_id=new.user_id and c.kind=new.transaction_type and c.is_internal_transfer
  order by c.created_at,c.id limit 1;
 end if;
 if target is not null then
  new.category_id:=target;
  new.categorization_source:='bank';
 end if;
 return new;
end;
$$;

-- The legacy Sber text match also runs for non-transfer categories.
create or replace function private.auto_link_transfers(p_user uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare candidate record; linked integer:=0; group_id uuid;
begin
 if p_user is null or p_user is distinct from (select auth.uid()) then raise exception 'Authentication required' using errcode='42501'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('auto-transfer:'||p_user::text,0));
 for candidate in
  with pairs as materialized (
   select d.id debit_id,c.id credit_id,d.updated_at debit_version,c.updated_at credit_version
   from public.transactions d
   join public.transactions c on c.user_id=d.user_id and c.transaction_type='income' and c.status='confirmed'
     and c.account_id<>d.account_id and c.transaction_date=d.transaction_date
     and c.account_currency=d.account_currency and c.account_amount=d.account_amount
   join public.categories dc on dc.id=d.category_id and dc.user_id=d.user_id
   join public.categories cc on cc.id=c.category_id and cc.user_id=c.user_id
   join public.accounts da on da.id=d.account_id and da.user_id=d.user_id
   join public.accounts ca on ca.id=c.account_id and ca.user_id=c.user_id
   left join public.banks db on db.id=da.bank_id
   left join public.banks cb on cb.id=ca.bank_id
   left join public.import_batches di on di.id=d.import_batch_id and di.user_id=d.user_id
   left join public.import_batches ci on ci.id=c.import_batch_id and ci.user_id=c.user_id
   where d.user_id=p_user and d.transaction_type='expense' and d.status='confirmed'
     and (
       (dc.is_internal_transfer and cc.is_internal_transfer)
       or (db.code='ameria_am' and cb.code='ameria_am'
         and ((di.format='ameria_account_xlsx_v1' and ci.format='ameria_xlsx_v1' and dc.is_internal_transfer and c.raw_description ilike '%transfer of own funds%')
           or (ci.format='ameria_account_xlsx_v1' and di.format='ameria_xlsx_v1' and cc.is_internal_transfer and d.raw_description ilike '%transfer of own funds%')))
       or (db.code='sber_ru' and cb.code='sber_ru' and di.format='sber_pdf_v1' and ci.format='sber_pdf_v1'
         and ((d.raw_description ilike '%SBERBANK ONL@IN KARTA-VKLAD%' and btrim(c.raw_description) ilike 'Зачисление%'
               and not private.is_sber_interest(c.raw_description))
           or (c.raw_description ilike '%SBERBANK ONL@IN VKLAD-KARTA%' and btrim(d.raw_description) ilike 'Списание%')))
     )
     and not exists(select 1 from public.transfer_groups g where g.user_id=p_user and (d.id in(g.debit_id,g.credit_id,g.fee_id) or c.id in(g.debit_id,g.credit_id,g.fee_id)))
     and not exists(select 1 from private.auto_transfer_exclusions x where x.user_id=p_user and x.debit_id=d.id and x.credit_id=c.id)
     and not exists(select 1 from public.transfer_rejections r where r.user_id=p_user and r.debit_id=d.id and r.credit_id=c.id and r.signature=md5((to_jsonb(d)-'updated_at'-'created_at')::text||':'||(to_jsonb(c)-'updated_at'-'created_at')::text))
  ), unique_pairs as (
   select *,count(*) over(partition by debit_id) debit_matches,count(*) over(partition by credit_id) credit_matches from pairs
  )
  select * from unique_pairs where debit_matches=1 and credit_matches=1 order by debit_id,credit_id
 loop
  begin
   group_id:=public.confirm_transfer(candidate.debit_id,candidate.credit_id,null,candidate.debit_version,candidate.credit_version,null);
   update public.transfer_groups set automatic=true where id=group_id and user_id=p_user;
   linked:=linked+1;
  exception when unique_violation or serialization_failure then
   -- Another request changed a posting or paired it while we were matching.
   continue;
  end;
 end loop;
 return linked;
end $$;
