-- Recalculate bank rows against current rules, including removed rules.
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
 if tg_op='UPDATE' and old.categorization_source<>'manual' then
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

-- Batch lock serializes refreshes with confirmation and cancellation.
create function private.refresh_statement_categories(p_user uuid,p_batch uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare b public.import_batches%rowtype; changed integer;
begin
 select * into b from public.import_batches where id=p_batch and user_id=p_user for update;
 if not found then raise exception 'Import not found' using errcode='42501'; end if;
 if b.status<>'ready' or b.format='cashradar_csv_v1' then return 0; end if;
 with previous as materialized (
  select id,category_id,categorization_source from public.import_items
  where batch_id=b.id and user_id=p_user and categorization_source<>'manual'
 ), updated as (
  update public.import_items i set raw_data=i.raw_data from previous p where i.id=p.id
  returning i.category_id is distinct from p.category_id or i.categorization_source is distinct from p.categorization_source as changed
 ) select count(*) filter(where updated.changed) into changed from updated;
 return changed;
end; $$;
revoke all on function private.refresh_statement_categories(uuid,uuid) from public,anon,authenticated;

create function public.refresh_statement_categories(p_batch_id uuid) returns integer
language plpgsql security definer set search_path='' as $$
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return private.refresh_statement_categories((select auth.uid()),p_batch_id);
end; $$;
revoke all on function public.refresh_statement_categories(uuid) from public,anon;
grant execute on function public.refresh_statement_categories(uuid) to authenticated;

-- The user reviews the updated preview if rules changed after it was opened.
alter function public.confirm_statement_import(uuid) rename to confirm_statement_import_unchecked;
revoke all on function public.confirm_statement_import_unchecked(uuid) from public,anon,authenticated,service_role;
create function public.confirm_statement_import(p_batch_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare n integer;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 n:=private.refresh_statement_categories((select auth.uid()),p_batch_id);
 if n>0 then return jsonb_build_object('review_required',true,'changed_count',n); end if;
 return public.confirm_statement_import_unchecked(p_batch_id);
end; $$;
revoke all on function public.confirm_statement_import(uuid) from public,anon;
grant execute on function public.confirm_statement_import(uuid) to authenticated;


create or replace function public.gmail_alfa_check(p_user uuid, p_account uuid, p_batch uuid,
  p_message text, p_attachment text, p_lease uuid, p_confirm boolean default false)
returns text language plpgsql security definer set search_path='' as $$
declare b public.import_batches%rowtype; old_sub text; confirmation jsonb;
begin
 perform 1 from public.gmail_import_jobs j where j.user_id=p_user and j.account_id=p_account
   and j.message_id=p_message and j.attachment_id=p_attachment and j.status='working'
   and j.lease_token=p_lease and j.lease_until>now() for update;
 if not found then return 'lease_expired'; end if;
 select * into b from public.import_batches where id=p_batch and user_id=p_user
   and account_id=p_account and format='alfa_xlsx_v1' for update;
 if not found then return 'wrong_format'; end if;
 if b.status='completed' then return 'completed'; end if;
 if b.status<>'ready' or b.row_count<1 or b.error_count<>0 then return 'not_ready'; end if;
 perform private.refresh_statement_categories(p_user,p_batch);
 perform 1 from public.accounts where id=p_account and user_id=p_user and is_active
   and currency=b.account_currency for update;
 if not found then return 'account_unavailable'; end if;
 -- Skip only a single, exact statement match with the same bank operation
 -- identifier. Similarity alone can represent a second legitimate purchase.
 update public.import_items i set duplicate_decision='skip', duplicate_signature=d.candidate_signature
 from public.import_item_details d, public.import_duplicate_candidates c, public.transactions t
 where i.batch_id=b.id and i.user_id=p_user and i.id=d.id and d.candidate_count=1
   and i.duplicate_decision is null and i.bank_operation_code is not null
   and c.item_id=i.id and c.candidate_type='transaction' and t.id=c.candidate_id
   and t.source='statement' and t.bank_operation_code=i.bank_operation_code
   and t.transaction_date=i.transaction_date and t.posting_date=i.posting_date
   and t.amount=i.amount and t.account_amount=i.account_amount and t.currency=i.currency
   and (select count(*) from public.transactions x where x.user_id=i.user_id and x.account_id=b.account_id
        and x.bank_operation_code=i.bank_operation_code)=1
   and (select count(*) from public.import_items x where x.user_id=i.user_id and x.batch_id=i.batch_id
        and x.bank_operation_code=i.bank_operation_code)=1;
 -- Bank identifiers can reveal overlaps even when the description changed.
 if exists(select 1 from public.import_items i
   join public.import_item_details d on d.id=i.id
   join public.transactions t on t.user_id=i.user_id and t.account_id=b.account_id
     and t.bank_operation_code=i.bank_operation_code
   where i.batch_id=b.id and i.user_id=p_user and i.bank_operation_code is not null
     and d.candidate_count=0) then return 'review_duplicates'; end if;
 if exists(select 1 from public.import_items i join public.import_items other
   on other.batch_id=i.batch_id and other.user_id=i.user_id and other.id<>i.id
   and other.bank_operation_code=i.bank_operation_code
   where i.batch_id=b.id and i.user_id=p_user and i.bank_operation_code is not null
     and not exists(select 1 from public.import_duplicate_candidates d where d.item_id=i.id))
   then return 'review_duplicates'; end if;
 if exists(select 1 from public.import_item_details d join public.import_items i on i.id=d.id
   where i.batch_id=b.id and i.user_id=p_user and
   ((d.candidate_count>0 and (d.duplicate_decision is null or d.duplicate_signature is distinct from d.candidate_signature))
   or (d.candidate_count=0 and d.duplicate_decision is not null))) then return 'review_duplicates'; end if;
 if p_confirm then
   old_sub:=current_setting('request.jwt.claim.sub',true);
   perform set_config('request.jwt.claim.sub',p_user::text,true);
   confirmation:=public.confirm_statement_import(p_batch);
   if coalesce((confirmation->>'review_required')::boolean,false) then
    perform set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
    return 'not_ready';
   end if;
   perform set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
   return 'completed';
 end if;
 return 'ready';
end; $$;
revoke all on function public.gmail_alfa_check(uuid,uuid,uuid,text,text,uuid,boolean) from public,anon,authenticated;
grant execute on function public.gmail_alfa_check(uuid,uuid,uuid,text,text,uuid,boolean) to service_role;

