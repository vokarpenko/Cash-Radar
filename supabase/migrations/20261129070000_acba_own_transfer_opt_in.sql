-- Bank descriptions are not universally proof of a transfer to oneself.
-- The owner explicitly enables a narrowly scoped pattern for their own ACBA.
create table public.bank_own_transfer_patterns (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 bank_id uuid not null references public.banks(id),
 pattern text not null check(length(btrim(pattern)) between 3 and 120 and length(public.normalize_merchant(pattern))>=3),
 created_at timestamptz not null default now(),
 unique(user_id,bank_id,pattern)
);
alter table public.bank_own_transfer_patterns enable row level security;
revoke all on public.bank_own_transfer_patterns from public,anon,authenticated;
grant select on public.bank_own_transfer_patterns to authenticated;
grant all on public.bank_own_transfer_patterns to service_role;
create policy bank_transfer_patterns_read on public.bank_own_transfer_patterns for select to authenticated using(user_id=(select auth.uid()));

create function public.acba_own_transfer_enabled() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.bank_own_transfer_patterns p join public.banks b on b.id=p.bank_id
  where p.user_id=(select auth.uid()) and b.code='acba_am' and p.pattern='Փոխանցում հաշվին (մոբայլ բանկինգ');
$$;
create function public.set_acba_own_transfer_enabled(p_enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=(select auth.uid()); b uuid;
begin
 if u is null or p_enabled is null then raise exception 'Invalid request' using errcode='42501'; end if;
 select id into b from public.banks where code='acba_am';
 if b is null then raise exception 'Bank unavailable'; end if;
 if p_enabled then
  insert into public.bank_own_transfer_patterns(user_id,bank_id,pattern)
  values(u,b,'Փոխանցում հաշվին (մոբայլ բանկինգ') on conflict(user_id,bank_id,pattern) do nothing;
 else
  delete from public.bank_own_transfer_patterns where user_id=u and bank_id=b and pattern='Փոխանցում հաշվին (մոբայլ բանկինգ';
 end if;
end; $$;
revoke all on function public.acba_own_transfer_enabled(), public.set_acba_own_transfer_enabled(boolean) from public,anon;
grant execute on function public.acba_own_transfer_enabled(), public.set_acba_own_transfer_enabled(boolean) to authenticated;

create function public.apply_acba_own_transfer_pattern(p_preview boolean default true) returns integer
language plpgsql security definer set search_path='' as $$
declare u uuid:=(select auth.uid()); n integer; old_flag text;
begin
 if u is null or p_preview is null or not public.acba_own_transfer_enabled() then raise exception 'Recognition unavailable' using errcode='42501'; end if;
 if p_preview then
  select count(*) into n from public.transactions t
   join public.accounts a on a.id=t.account_id and a.user_id=t.user_id
   join public.banks b on b.id=a.bank_id and b.code='acba_am'
   join (select distinct on (kind) id,user_id,kind from public.categories where user_id=u and is_internal_transfer order by kind,created_at,id) c
    on c.user_id=t.user_id and c.kind=t.transaction_type
   where t.user_id=u and t.source='statement' and t.category_id<>c.id
    and strpos(public.normalize_merchant(t.raw_description),public.normalize_merchant('Փոխանցում հաշվին (մոբայլ բանկինգ'))>0
    and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id));
  return n;
 end if;
 old_flag:=current_setting('cash_radar.applying_rule',true);
 perform set_config('cash_radar.applying_rule','yes',true);
 update public.transactions t set category_id=c.id
 from public.accounts a join public.banks b on b.id=a.bank_id and b.code='acba_am',
   (select distinct on (kind) id,kind from public.categories where user_id=u and is_internal_transfer order by kind,created_at,id) c
 where t.user_id=u and a.id=t.account_id and a.user_id=t.user_id and c.kind=t.transaction_type
   and t.source='statement' and t.category_id<>c.id
   and strpos(public.normalize_merchant(t.raw_description),public.normalize_merchant('Փոխանցում հաշվին (մոբայլ բանկինգ'))>0
   and not exists(select 1 from public.transfer_groups g where g.user_id=t.user_id and t.id in(g.debit_id,g.credit_id,g.fee_id));
 get diagnostics n=row_count;
 perform set_config('cash_radar.applying_rule',coalesce(old_flag,''),true);
 return n;
end; $$;
revoke all on function public.apply_acba_own_transfer_pattern(boolean) from public,anon;
grant execute on function public.apply_acba_own_transfer_pattern(boolean) to authenticated;

create or replace function private.categorize_import_item() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_bank uuid; v_format text; v_result record; v_default uuid; v_bank_category text; v_bank_target uuid;
begin
 select format,bank_id into v_format,v_bank from public.import_batches where id=new.batch_id and user_id=new.user_id;
 if v_format='alfa_xlsx_v1' then
  new.posting_date:=nullif(new.raw_data->>'posting_date','')::date;
  new.bank_operation_code:=nullif(btrim(new.raw_data->>'bank_operation_code'),'');
  new.original_amount_known:=false;
  if new.posting_date is null or new.bank_operation_code is null then raise exception 'Missing Alfa posting data' using errcode='22023'; end if;
 end if;
 if v_format='cashradar_csv_v1' then new.categorization_source:='manual'; return new; end if;
 -- ARCA's AD column is a commission, so the parser records the merchant
 -- separately while retaining the original statement cells in raw_data.
 if v_format='acba_xlsx_v1' and new.raw_data ? '_cashradar_merchant' then
  new.merchant_name:=left(nullif(btrim(coalesce(nullif(new.raw_data->>'_cashradar_merchant',''),new.raw_description,'')),''),500);
 else
  new.merchant_name:=left(nullif(btrim(coalesce(new.raw_data->>'AD',new.raw_description,'')),''),500);
 end if;
 if coalesce(new.raw_data->>'mcc','') ~ '^[0-9]{4}$' then new.mcc:=new.raw_data->>'mcc'; end if;
 v_default:=new.category_id;
 -- On reevaluation, start from the ordinary fallback, not a previously
 -- inferred bank category. This lets new rules and corrections take priority.
 if v_format='alfa_xlsx_v1' then
  select c.id into v_default from public.categories c where c.user_id=new.user_id and c.kind=new.transaction_type
   and c.name=case when new.transaction_type='income' then 'Прочие доходы' else 'Прочие расходы' end order by c.parent_id nulls first,c.id limit 1;
  v_default:=coalesce(v_default,new.category_id);
 end if;
 if tg_op='UPDATE' and (old.categorization_source='ai' or (v_format='acba_xlsx_v1' and old.categorization_source='rule')) then
  select c.id into v_default from public.categories c where c.user_id=new.user_id and c.kind=new.transaction_type
   and c.name=case when new.transaction_type='income' then 'Прочие доходы' else 'Прочие расходы' end order by c.parent_id nulls first,c.id limit 1;
  v_default:=coalesce(v_default,new.category_id);
 end if;
 select * into v_result from private.evaluate_category(new.user_id,new.transaction_type,new.merchant_name,new.mcc,v_default);
 -- Only explicit per-user, per-bank patterns may classify a transfer by text.
 if v_result.source not in ('rule','alias') and exists (
   select 1 from public.bank_own_transfer_patterns p where p.user_id=new.user_id and p.bank_id=v_bank
     and strpos(public.normalize_merchant(new.raw_description),public.normalize_merchant(p.pattern))>0
 ) then
  select c.id into v_bank_target from public.categories c where c.user_id=new.user_id
    and c.kind=new.transaction_type and c.is_internal_transfer order by c.created_at,c.id limit 1;
  if v_bank_target is not null then v_result.category_id:=v_bank_target; v_result.source:='rule'; end if;
 end if;

 if v_format='alfa_xlsx_v1' and new.transaction_type='expense' and v_result.source='fallback' then
  v_bank_category:=case lower(regexp_replace(btrim(coalesce(new.raw_data->>'E','')), '\s+', ' ', 'g'))
   when 'супермаркеты' then 'Продукты'
   when 'кафе и рестораны' then 'Рестораны'
   when 'фастфуд' then 'Рестораны'
   when 'маркетплейсы' then 'Покупки'
   when 'азс' then 'Автомобиль'
   when 'такси' then 'Такси'
   when 'транспорт' then 'Транспорт'
   when 'авто' then 'Автомобиль'
   when 'путешествия' then 'Путешествия'
   when 'авиабилеты' then 'Путешествия'
   when 'ж/д билеты' then 'Путешествия'
   when 'отели' then 'Путешествия'
   when 'аптеки' then 'Здоровье'
   when 'здоровье' then 'Здоровье'
   when 'косметика' then 'Покупки'
   when 'дом и ремонт' then 'Покупки'
   when 'техника и электроника' then 'Покупки'
   when 'одежда и обувь' then 'Покупки'
   when 'ювелирные изделия' then 'Покупки'
   when 'цветы' then 'Покупки'
   when 'детские товары' then 'Покупки'
   when 'книги и канцтовары' then 'Покупки'
   when 'цифровые товары' then 'Покупки'
   when 'развлечения' then 'Развлечения'
   when 'связь и интернет' then 'Связь'
   when 'коммунальные платежи' then 'Коммунальные услуги'
   else null end;
  if v_bank_category is not null then
   select c.id into v_bank_target from public.categories c
    where c.user_id=new.user_id and c.kind='expense' and c.name=v_bank_category order by c.parent_id nulls first,c.id limit 1;
   if v_bank_target is not null then v_result.category_id:=v_bank_target; v_result.source:='bank'; end if;
  end if;
 end if;
 new.category_id:=v_result.category_id; new.categorization_source:=v_result.source; new.normalized_merchant:=nullif(v_result.normalized_merchant,'');
 return new;
end;
$$;
