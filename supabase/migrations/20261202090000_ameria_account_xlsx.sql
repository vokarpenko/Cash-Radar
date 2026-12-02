-- Account statements have their own format and never enter AI categorization.
alter table public.import_batches drop constraint import_batches_format_check;
alter table public.import_batches add constraint import_batches_format_check check (format in ('cashradar_csv_v1','ameria_xlsx_v1','ameria_account_xlsx_v1','acba_xlsx_v1','alfa_xlsx_v1','sber_pdf_v1','raiffeisen_csv_v1'));
alter table public.import_batches drop constraint import_batch_object_path;
alter table public.import_batches add constraint import_batch_object_path check (object_path = user_id::text || '/' || file_sha256 || case when format='sber_pdf_v1' then '.pdf' when format in ('ameria_xlsx_v1','ameria_account_xlsx_v1','acba_xlsx_v1','alfa_xlsx_v1') then '.xlsx' else '.csv' end);

create or replace function public.register_statement_import(
  p_user_id uuid, p_account_id uuid, p_currency text, p_filename text,
  p_sha256 text, p_items jsonb, p_errors jsonb, p_error_count integer, p_format text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_batch uuid; v_existing public.import_batches%rowtype; v_account public.accounts%rowtype;
begin
  if p_format not in ('cashradar_csv_v1', 'ameria_xlsx_v1', 'acba_xlsx_v1', 'alfa_xlsx_v1','sber_pdf_v1','raiffeisen_csv_v1','ameria_account_xlsx_v1') or p_user_id is null or p_account_id is null or p_sha256 !~ '^[0-9a-f]{64}$' or
     jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 500 or
     jsonb_typeof(p_errors) <> 'array' or jsonb_array_length(p_errors) > 100 or
     p_error_count < jsonb_array_length(p_errors) or p_error_count > 5000 then
    raise exception 'Invalid import payload' using errcode = '22023';
  end if;
  select * into v_account from public.accounts where user_id = p_user_id and id = p_account_id and is_active;
  if not found or v_account.currency <> p_currency then raise exception 'Account unavailable or currency changed' using errcode = '22023'; end if;
  if p_format in ('ameria_xlsx_v1','ameria_account_xlsx_v1') and not exists(select 1 from public.banks where id = v_account.bank_id and code = 'ameria_am') then raise exception 'Ameria account required' using errcode = '22023'; end if;
  if p_format = 'acba_xlsx_v1' and not exists(select 1 from public.banks where id = v_account.bank_id and code = 'acba_am') then raise exception 'ACBA account required' using errcode = '22023'; end if;
  if p_format = 'alfa_xlsx_v1' and not exists(select 1 from public.banks where id = v_account.bank_id and code = 'alfa_ru') then raise exception 'Alfa account required' using errcode = '22023'; end if;
  if p_format = 'sber_pdf_v1' and not exists(select 1 from public.banks where id=v_account.bank_id and code='sber_ru') then raise exception 'Sber account required' using errcode='22023'; end if;
  if p_format='raiffeisen_csv_v1' and not exists(select 1 from public.banks where id=v_account.bank_id and code='raiffeisen_ru') then raise exception 'Raiffeisen account required' using errcode='22023'; end if;
  insert into public.import_batches(user_id, account_id, account_currency, bank_id, original_filename, object_path, file_sha256, format, status, row_count, error_count, errors)
  values (p_user_id, p_account_id, p_currency, v_account.bank_id, p_filename, p_user_id::text || '/' || p_sha256 || case when p_format='sber_pdf_v1' then '.pdf' when p_format in ('ameria_xlsx_v1','ameria_account_xlsx_v1','acba_xlsx_v1','alfa_xlsx_v1') then '.xlsx' else '.csv' end, p_sha256,
    p_format, case when p_error_count = 0 and jsonb_array_length(p_items) > 0 then 'ready' else 'invalid' end,
    jsonb_array_length(p_items), p_error_count, p_errors)
  on conflict (user_id, file_sha256) where status in ('ready','completed') do nothing returning id into v_batch;
  if v_batch is null then
    select * into v_existing from public.import_batches where user_id = p_user_id and file_sha256 = p_sha256 and status in ('ready','completed');
    return jsonb_build_object('id', v_existing.id, 'status', v_existing.status, 'duplicate', true);
  end if;
  insert into public.import_items(user_id,batch_id,row_number,transaction_date,transaction_type,amount,currency,account_amount,category_id,raw_description,raw_data,commission_amount,commission_category_id)
  select p_user_id,v_batch,x.row_number,x.transaction_date,x.transaction_type,x.amount,x.currency,x.account_amount,x.category_id,x.raw_description,x.raw_data,x.commission_amount,x.commission_category_id
  from jsonb_to_recordset(p_items) as x(row_number integer, transaction_date date, transaction_type text, amount numeric, currency text, account_amount numeric, category_id uuid, raw_description text, raw_data jsonb, commission_amount numeric, commission_category_id uuid);
  if exists(select 1 from public.import_items i join public.categories c on c.id = i.commission_category_id and c.user_id = i.user_id where i.batch_id = v_batch and c.kind <> 'expense') then raise exception 'Invalid commission category' using errcode = '22023'; end if;
  if exists(select 1 from public.import_items where batch_id = v_batch and currency = p_currency and amount <> account_amount) then
    raise exception 'Amounts differ for same currency' using errcode = '22023';
  end if;
  update public.import_batches set period_start = (select min(transaction_date) from public.import_items where batch_id = v_batch),
    period_end = (select max(transaction_date) from public.import_items where batch_id = v_batch) where id = v_batch;
  return jsonb_build_object('id', v_batch, 'status', case when p_error_count = 0 and jsonb_array_length(p_items) > 0 then 'ready' else 'invalid' end, 'duplicate', false);
end;
$$;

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
 if v_format='raiffeisen_csv_v1' then
  new.posting_date:=nullif(new.raw_data->>'posting_date','')::date;
  new.bank_operation_code:=nullif(btrim(new.raw_data->>'bank_operation_code'),'');
  if new.posting_date is null then raise exception 'Missing Raiffeisen posting date' using errcode='22023'; end if;
 end if;
 if v_format='sber_pdf_v1' then new.original_amount_known:=false; end if;
 if v_format in ('cashradar_csv_v1','ameria_account_xlsx_v1') then new.categorization_source:='manual'; return new; end if;
 -- ARCA's AD column is a commission, so the parser records the merchant
 -- separately while retaining the original statement cells in raw_data.
 if v_format='raiffeisen_csv_v1' and private.raiffeisen_card_merchant(new.raw_description) is not null then
  new.merchant_name:=private.raiffeisen_card_merchant(new.raw_description);
 elsif v_format='acba_xlsx_v1' and new.raw_data ? '_cashradar_merchant' then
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
 if tg_op='UPDATE' and old.categorization_source<>'manual' then
  select c.id into v_default from public.categories c where c.user_id=new.user_id and c.kind=new.transaction_type
   and c.name=case when new.transaction_type='income' then 'Прочие доходы' else 'Прочие расходы' end order by c.parent_id nulls first,c.id limit 1;
  v_default:=coalesce(v_default,new.category_id);
 end if;
 if v_format='raiffeisen_csv_v1' and new.merchant_name is distinct from new.raw_description then
  select * into v_result from private.evaluate_category(new.user_id,new.transaction_type,new.raw_description,new.mcc,v_default);
  if v_result.source not in ('rule','alias') then
   select * into v_result from private.evaluate_category(new.user_id,new.transaction_type,new.merchant_name,new.mcc,v_default);
  end if;
 else
  select * into v_result from private.evaluate_category(new.user_id,new.transaction_type,new.merchant_name,new.mcc,v_default);
 end if;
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
         and ((d.raw_description ilike '%SBERBANK ONL@IN KARTA-VKLAD%' and btrim(c.raw_description) ilike 'Зачисление%')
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
