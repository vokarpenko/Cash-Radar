-- The test runner applies the new migration at the marked point, inside this
-- transaction; all synthetic records and schema changes are rolled back.
begin;
insert into auth.users(id,email,aud,role) values
 ('cf000000-0000-4000-8000-000000000001','cash-withdrawal-test@example.test','authenticated','authenticated'),
 ('cf000000-0000-4000-8000-000000000017','cash-renamed-transfer@example.test','authenticated','authenticated');
insert into public.categories(user_id,name,kind,is_internal_transfer)
values ('cf000000-0000-4000-8000-000000000017','Снятие наличных','expense',true);
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'cf000000-0000-4000-8000-000000000002','cf000000-0000-4000-8000-000000000001','Synthetic ACBA','card',id,'AMD',0
from public.banks where code='acba_am';
insert into public.import_batches(id,user_id,account_id,account_currency,bank_id,original_filename,object_path,file_sha256,format,status,row_count,error_count)
select 'cf000000-0000-4000-8000-000000000003',a.user_id,a.id,'AMD',a.bank_id,'synthetic.xlsx',a.user_id::text||'/'||repeat('a',64)||'.xlsx',repeat('a',64),'acba_xlsx_v1','completed',2,0
from public.accounts a where id='cf000000-0000-4000-8000-000000000002';
insert into public.transactions(id,user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,import_batch_id,categorization_source)
select i.id,a.user_id,a.id,c.id,'expense','2026-10-27',100,'AMD',100,'AMD',i.description,'statement',
 'cf000000-0000-4000-8000-000000000003',i.provenance
from public.accounts a join public.categories c on c.user_id=a.user_id and c.kind='expense' and c.name='Прочие расходы'
cross join (values
 ('cf000000-0000-4000-8000-000000000004'::uuid,'Կանխիկացում · ATM ACBA SYNTHETIC','fallback'),
 ('cf000000-0000-4000-8000-000000000005'::uuid,'Կանխիկացում · ATM ACBA SYNTHETIC','manual'),
 ('cf000000-0000-4000-8000-000000000006'::uuid,'Synthetic purchase · ATM SHOP','fallback'),
 ('cf000000-0000-4000-8000-000000000007'::uuid,'Կանխիկացում · միջնորդավճար ATM','fallback')
) i(id,description,provenance) where a.id='cf000000-0000-4000-8000-000000000002';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select 'cf000000-0000-4000-8000-000000000010','cf000000-0000-4000-8000-000000000001','Synthetic Ameria','card',id,'AMD',0
from public.banks where code='ameria_am';
insert into public.import_batches(id,user_id,account_id,account_currency,bank_id,original_filename,object_path,file_sha256,format,status,row_count,error_count)
select f.id,a.user_id,a.id,'AMD',a.bank_id,'synthetic.xlsx',a.user_id::text||'/'||repeat(f.ch,64)||'.xlsx',repeat(f.ch,64),f.format,'ready',1,0
from public.accounts a cross join (values
 ('cf000000-0000-4000-8000-000000000011'::uuid,'b','ameria_xlsx_v1'),
 ('cf000000-0000-4000-8000-000000000012'::uuid,'c','ameria_account_xlsx_v1')
) f(id,ch,format) where a.id='cf000000-0000-4000-8000-000000000010';
insert into public.transactions(id,user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,import_batch_id,categorization_source)
select 'cf000000-0000-4000-8000-000000000015',a.user_id,a.id,c.id,'expense','2026-10-27',100,'AMD',100,'AMD','Ք: ATM 123 Synthetic address','statement',
 'cf000000-0000-4000-8000-000000000011','fallback'
from public.accounts a join public.categories c on c.user_id=a.user_id and c.kind='expense' and c.name='Прочие расходы'
where a.id='cf000000-0000-4000-8000-000000000010';
-- APPLY_MIGRATION
insert into auth.users(id,email,aud,role) values
 ('cf000000-0000-4000-8000-000000000008','cash-new-user@example.test','authenticated','authenticated');
do $$
begin
 if (select count(*) from public.categories where user_id='cf000000-0000-4000-8000-000000000001' and kind='expense' and name='Снятие наличных')<>1
 or (select count(*) from public.categories where user_id='cf000000-0000-4000-8000-000000000008' and kind='expense' and name='Снятие наличных')<>1 then
  raise exception 'Missing category for existing or new user';
 end if;
 if (select count(*) from public.categories where user_id='cf000000-0000-4000-8000-000000000017' and name='Снятие наличных' and not is_internal_transfer)<>1 then
  raise exception 'Renamed transfer category prevents creation of expense category';
 end if;
 if not exists(select 1 from public.transactions t join public.categories c on c.id=t.category_id
  where t.id='cf000000-0000-4000-8000-000000000004' and c.name='Снятие наличных' and t.categorization_source='bank') then
  raise exception 'Historical ACBA withdrawal not classified';
 end if;
 if not exists(select 1 from public.transactions t join public.categories c on c.id=t.category_id
  where t.id='cf000000-0000-4000-8000-000000000015' and c.name='Снятие наличных' and t.categorization_source='bank') then
  raise exception 'Historical Ameria withdrawal not classified';
 end if;
 if exists(select 1 from public.transactions t join public.categories c on c.id=t.category_id
  where t.id in ('cf000000-0000-4000-8000-000000000005','cf000000-0000-4000-8000-000000000006','cf000000-0000-4000-8000-000000000007') and c.name='Снятие наличных') then
  raise exception 'Manual, unrelated ATM purchase or fee changed';
 end if;
 if (select current_balance::numeric from public.account_balances where id='cf000000-0000-4000-8000-000000000002') <> -400
 or not exists(select 1 from public.income_expense_transactions where id='cf000000-0000-4000-8000-000000000004') then
  raise exception 'Withdrawal must remain an expense without changing balance';
 end if;
 if not private.is_cash_withdrawal('ameria_am','Ք: ATM 123 Synthetic address')
 or not private.is_cash_withdrawal('ameria_am','Cash withdrawal ATM 123')
 or private.is_cash_withdrawal('ameria_am','ATM MARKET 123')
 or private.is_cash_withdrawal('ameria_am','Cash withdrawal fee')
 or private.is_cash_withdrawal('acba_am','Synthetic purchase · ATM 123') then
  raise exception 'Ameria/ACBA withdrawal matching is incorrect';
 end if;
end $$;
insert into public.import_items(id,user_id,batch_id,row_number,transaction_date,transaction_type,amount,currency,account_amount,category_id,raw_description,raw_data)
select 'cf000000-0000-4000-8000-000000000009',c.user_id,'cf000000-0000-4000-8000-000000000003',2,'2026-10-27','expense',100,'AMD',100,c.id,
 'Կանխիկացում · ATM ACBA SYNTHETIC',jsonb_build_object('_cashradar_merchant','ATM ACBA SYNTHETIC')
from public.categories c where c.user_id='cf000000-0000-4000-8000-000000000001' and c.kind='expense' and c.name='Прочие расходы';
do $$ begin
 if not exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id
  where i.id='cf000000-0000-4000-8000-000000000009' and c.name='Снятие наличных' and i.categorization_source='bank') then
  raise exception 'New ACBA withdrawal not classified';
 end if;
end $$;
insert into public.import_items(id,user_id,batch_id,row_number,transaction_date,transaction_type,amount,currency,account_amount,category_id,raw_description,raw_data)
select f.id,c.user_id,f.batch,2,'2026-10-27','expense',100,'AMD',100,c.id,'Ք: ATM 123 Synthetic address','{}'::jsonb
from public.categories c cross join (values
 ('cf000000-0000-4000-8000-000000000013'::uuid,'cf000000-0000-4000-8000-000000000011'::uuid),
 ('cf000000-0000-4000-8000-000000000014'::uuid,'cf000000-0000-4000-8000-000000000012'::uuid)
) f(id,batch) where c.user_id='cf000000-0000-4000-8000-000000000001' and c.kind='expense' and c.name='Прочие расходы';
do $$ begin
 if (select count(*) from public.import_items i join public.categories c on c.id=i.category_id
  where i.id in ('cf000000-0000-4000-8000-000000000013','cf000000-0000-4000-8000-000000000014')
    and c.name='Снятие наличных' and i.categorization_source='bank') <> 2 then
  raise exception 'Ameria card/account withdrawals not classified';
 end if;
end $$;
select private.refresh_statement_categories('cf000000-0000-4000-8000-000000000001','cf000000-0000-4000-8000-000000000012');
do $$ begin
 if not exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id
  where i.id='cf000000-0000-4000-8000-000000000014' and c.name='Снятие наличных' and i.categorization_source='bank') then
  raise exception 'Ameria withdrawal category did not survive refresh';
 end if;
end $$;
insert into public.category_rules(user_id,kind,match_type,pattern,category_id,priority)
select user_id,'expense','merchant_contains','ATM RULED',id,100
from public.categories where user_id='cf000000-0000-4000-8000-000000000001' and kind='expense' and name='Продукты';
insert into public.import_items(id,user_id,batch_id,row_number,transaction_date,transaction_type,amount,currency,account_amount,category_id,raw_description,raw_data)
select 'cf000000-0000-4000-8000-000000000016',c.user_id,'cf000000-0000-4000-8000-000000000003',3,'2026-10-27','expense',100,'AMD',100,c.id,
 'Կանխիկացում · ATM RULED',jsonb_build_object('_cashradar_merchant','ATM RULED')
from public.categories c where c.user_id='cf000000-0000-4000-8000-000000000001' and c.kind='expense' and c.name='Прочие расходы';
do $$ begin
 if not exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id
  where i.id='cf000000-0000-4000-8000-000000000016' and c.name='Продукты' and i.categorization_source='rule') then
  raise exception 'Explicit user rule did not take priority';
 end if;
end $$;
update public.import_items set category_id=(select id from public.categories where user_id='cf000000-0000-4000-8000-000000000001' and name='Продукты' and kind='expense'), categorization_source='manual'
where id='cf000000-0000-4000-8000-000000000009';
update public.import_batches set status='ready' where id='cf000000-0000-4000-8000-000000000003';
select private.refresh_statement_categories('cf000000-0000-4000-8000-000000000001','cf000000-0000-4000-8000-000000000003');
do $$ begin
 if not exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id
  where i.id='cf000000-0000-4000-8000-000000000009' and c.name='Продукты' and i.categorization_source='manual') then
  raise exception 'Manual category did not survive refresh';
 end if;
end $$;
rollback;
