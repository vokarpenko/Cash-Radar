create function private.raiffeisen_card_merchant(p_description text) returns text
language plpgsql immutable set search_path='' as $$
declare parts text[]; name text;
begin
 parts:=regexp_match(btrim(p_description), '^(?:Оплата покупки по карте|Возврат товара по карте)[.][[:space:]]*CARD[[:space:]]+[*•]+[0-9]{4}[[:space:]]+[0-9]{2}[A-Z]{3}[[:space:]]+[A-Z]{3}[[:space:]]+[0-9]+(?:[.,][0-9]{1,2})?[[:space:]]+(.+)$', 'i');
 if parts is null then return null; end if;
 name:=btrim(regexp_replace(parts[1], '[[:space:]]+', ' ', 'g'));
 if length(name) not between 3 and 80 or name ~ '[0-9]{8}' or name ~* '(https?://|www[.]|@)' then return null; end if;
 return name;
end $$;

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
 if v_format='cashradar_csv_v1' then new.categorization_source:='manual'; return new; end if;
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

create or replace function private.ai_candidates(p_user uuid,p_batch uuid)
returns table(group_id text, merchant text, kind text, item_count bigint)
language sql stable security definer set search_path='' as $$
 select pg_catalog.md5(i.transaction_type||':'||public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))),
        min(coalesce(nullif(i.merchant_name,''),i.raw_description)), i.transaction_type, count(*)
 from public.import_items i join public.import_batches b on b.id=i.batch_id and b.user_id=i.user_id
 cross join lateral private.evaluate_category(i.user_id,i.transaction_type,coalesce(nullif(i.merchant_name,''),i.raw_description),i.mcc,i.category_id) e
 where i.user_id=p_user and i.batch_id=p_batch and b.status in ('ready','completed')
   and b.format in ('acba_xlsx_v1','ameria_xlsx_v1','alfa_xlsx_v1','raiffeisen_csv_v1') and i.categorization_source='fallback'
   and (b.format<>'raiffeisen_csv_v1' or length(btrim(coalesce(nullif(i.merchant_name,''),i.raw_description))) between 3 and 80)
   and not (b.format='raiffeisen_csv_v1' and i.transaction_type='income' and btrim(coalesce(i.raw_description,'')) ~* '^выплата[[:space:]]+к[эе]шб[еэ]к[а-я]*[.]?$')
   and i.duplicate_decision is distinct from 'skip' and e.source='fallback'
   and e.normalized_merchant=public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))
   and length(public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description)))>=3
   and not exists(select 1 from public.ai_merchant_rules r where r.user_id=i.user_id and r.kind=i.transaction_type and r.merchant_key=e.normalized_merchant)
   and not exists(select 1 from public.ai_unrecognized_merchants u where u.user_id=i.user_id and u.kind=i.transaction_type and u.merchant_key=e.normalized_merchant)
   and not exists(select 1 from public.ai_suggestions s where s.user_id=i.user_id and s.kind=i.transaction_type and s.merchant_key=e.normalized_merchant)
 group by i.transaction_type,public.normalize_merchant(coalesce(nullif(i.merchant_name,''),i.raw_description))
 order by min(coalesce(nullif(i.merchant_name,''),i.raw_description)),i.transaction_type;
$$;

-- Update only unclassified preview rows and leave saved transactions and manual categories untouched.
update public.import_items i set merchant_name=private.raiffeisen_card_merchant(i.raw_description),
 normalized_merchant=public.normalize_merchant(private.raiffeisen_card_merchant(i.raw_description))
from public.import_batches b where b.id=i.batch_id and b.user_id=i.user_id
 and b.format='raiffeisen_csv_v1' and b.status in ('ready','completed') and i.categorization_source='fallback'
 and private.raiffeisen_card_merchant(i.raw_description) is not null;
