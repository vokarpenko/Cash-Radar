\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('83000000-0000-4000-8000-000000000001','sber-test@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '83000000-0000-4000-8000-000000000002','83000000-0000-4000-8000-000000000001','Synthetic Sber','bank',id,'RUB',100 from public.banks where code='sber_ru';
do $$
declare result jsonb; category uuid; batch uuid;
begin
 select id into category from public.categories where user_id='83000000-0000-4000-8000-000000000001' and kind='income' and name='Прочие доходы' limit 1;
 result:=public.register_statement_import('83000000-0000-4000-8000-000000000001','83000000-0000-4000-8000-000000000002','RUB','synthetic.pdf',repeat('a',64),jsonb_build_array(jsonb_build_object('row_number',2,'transaction_date','2026-11-20','transaction_type','income','amount','20','currency','RUB','account_amount','20','category_id',category,'raw_description','Synthetic transfer','raw_data',jsonb_build_object('statement_kind','card'))),'[]'::jsonb,0,'sber_pdf_v1');
 if result->>'status'<>'ready' then raise exception 'Import not prepared'; end if;
 batch:=(result->>'id')::uuid;
 if not exists(select 1 from public.import_batches where id=batch and format='sber_pdf_v1' and object_path like '%.pdf') then raise exception 'Bad file format'; end if;
 if not exists(select 1 from public.import_items where batch_id=batch and original_amount_known=false) then raise exception 'Original amount marked known'; end if;
 perform set_config('request.jwt.claims','{"sub":"83000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
 result:=public.confirm_statement_import(batch);
 if (result->>'imported_count')::integer<>1 then raise exception 'Import not confirmed'; end if;
 if (select current_balance::numeric from public.account_balances where id='83000000-0000-4000-8000-000000000002')<>120 then raise exception 'Incorrect Sber balance'; end if;
end $$;
do $$
declare owner_id uuid:='83000000-0000-4000-8000-000000000001'; batch uuid; rows_json jsonb; result jsonb;
begin
 select jsonb_agg(jsonb_build_object(
   'row_number',v.n+1,'transaction_date','2026-12-06','transaction_type',v.kind,
   'amount',v.n::text,'account_amount',v.n::text,'currency','RUB','category_id',c.id,
   'raw_description',v.description,'raw_data',jsonb_build_object('statement_kind',v.statement_kind)
 )) into rows_json from (values
  (1,'income','deposit','Зачисление'),
  (2,'expense','deposit','Списание'),
  (3,'income','card','Прочие операции SBERBANK ONL@IN VKLAD-KARTA. Операция по счету ****1234'),
  (4,'expense','card','SBERBANK ONL@IN KARTA-VKLAD'),
  (5,'expense','card','Оплата по QR-коду СБП LISSKINS. Операция по карте ****1234'),
  (6,'income','deposit','Зачисление процентов'),
  (7,'income','deposit','Капитализация'),
  (8,'income','deposit','ВЫПЛАТА ПРОЦЕНТОВ ПО ВКЛАДУ'),
  (9,'income','deposit','Начисление %')
 ) v(n,kind,statement_kind,description)
 join public.categories c on c.user_id=owner_id and c.kind=v.kind
   and c.name=case v.kind when 'income' then 'Прочие доходы' else 'Прочие расходы' end;
 result:=public.register_statement_import(owner_id,'83000000-0000-4000-8000-000000000002',
   'RUB','own.pdf',repeat('b',64),rows_json,'[]'::jsonb,0,'sber_pdf_v1');
 batch:=(result->>'id')::uuid;
 if (select count(*) from public.import_items i join public.categories c on c.id=i.category_id
     where i.batch_id=batch and c.kind=i.transaction_type and
     ((i.row_number<=5 and c.is_internal_transfer and i.categorization_source='bank')
       or (i.row_number=6 and not c.is_internal_transfer)
       or (i.row_number>=7 and not c.is_internal_transfer and c.name='Проценты по вкладам')))<>9 then
  raise exception 'Incorrect Sber transfer preview';
 end if;
 perform public.set_import_item_category((select id from public.import_items where batch_id=batch and row_number=2),
   (select id from public.categories where user_id=owner_id and name='Прочие доходы' and kind='income' limit 1));
 perform public.confirm_statement_import(batch);
 if (select count(*) from public.transactions t join public.categories c on c.id=t.category_id
     where t.import_batch_id=batch and c.is_internal_transfer)<>3
    or not exists(select 1 from public.transactions where import_batch_id=batch and amount=1 and categorization_source='manual') then
  raise exception 'Sber confirmation lost manual or automatic category';
 end if;
 -- A card debit of the same amount on the same day must not hide interest.
 insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
 select '83000000-0000-4000-8000-000000000003',owner_id,'Card','card',id,'RUB',100
 from public.banks where code='sber_ru';
 result:=public.register_statement_import(owner_id,'83000000-0000-4000-8000-000000000003',
   'RUB','card.pdf',repeat('c',64),jsonb_build_array(jsonb_build_object(
     'row_number',2,'transaction_date','2026-12-06','transaction_type','expense',
     'amount','6','currency','RUB','account_amount','6',
     'category_id',(select id from public.categories where user_id=owner_id and name='Прочие расходы' limit 1),
     'raw_description','SBERBANK ONL@IN KARTA-VKLAD','raw_data',jsonb_build_object('statement_kind','card')
   )),'[]'::jsonb,0,'sber_pdf_v1');
 perform public.confirm_statement_import((result->>'id')::uuid);
 if (select count(*) from public.categories where user_id=owner_id and name='Проценты по вкладам')<>1
    or (select sum(account_amount::numeric) from public.period_analytics_activity('2026-12-06','2026-12-06')
        where transaction_type='income' and category_name='Проценты по вкладам') is distinct from 30 then
  raise exception 'Sber interest missing from income analytics';
 end if;
end $$;
rollback;
