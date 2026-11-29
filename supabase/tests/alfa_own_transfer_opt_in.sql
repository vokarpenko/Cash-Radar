\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('9a000000-0000-4000-8000-000000000001','alfa-optin-a@example.test','authenticated','authenticated'),
 ('9a000000-0000-4000-8000-000000000002','alfa-optin-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '9b000000-0000-4000-8000-000000000001','9a000000-0000-4000-8000-000000000001','Alfa','bank',id,'RUB',0 from public.banks where code='alfa_ru';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '9b000000-0000-4000-8000-000000000002','9a000000-0000-4000-8000-000000000001','Other','bank',id,'RUB',0 from public.banks where code='ameria_am';
select set_config('test.item',jsonb_build_array(jsonb_build_object('row_number',26,'transaction_date','2026-11-01',
 'transaction_type','expense','amount','100','currency','RUB','account_amount','100',
 'category_id',(select id from public.categories where user_id='9a000000-0000-4000-8000-000000000001' and kind='expense' and name='Прочие расходы'),
 'raw_description','Внутрибанковский перевод между счетами, SYNTHETIC',
 'raw_data',jsonb_build_object('posting_date','2026-11-01','bank_operation_code','SYNTHETIC')))::text,true);
select set_config('test.batch',(public.register_statement_import('9a000000-0000-4000-8000-000000000001','9b000000-0000-4000-8000-000000000001','RUB','alfa.xlsx',repeat('e',64),current_setting('test.item')::jsonb,'[]',0,'alfa_xlsx_v1')->>'id'),true);
do $$ begin
 if exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.batch')::uuid and c.is_internal_transfer) then raise exception 'Alfa recognition enabled without consent'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"9a000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select public.set_alfa_own_transfer_enabled(true);
select public.reapply_import_categories(current_setting('test.batch')::uuid);
do $$ begin
 if not exists(select 1 from public.import_item_details i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.batch')::uuid and c.is_internal_transfer) then raise exception 'Alfa transfer not classified'; end if;
end $$;
select public.confirm_statement_import(current_setting('test.batch')::uuid);
do $$ begin
 if exists(select 1 from public.monthly_analytics_activity('2026-11-01')) then raise exception 'Alfa transfer counted as expense'; end if;
 if (select current_balance::numeric from public.account_balances where name='Alfa')<>-100 then raise exception 'Alfa transfer did not affect balance'; end if;
end $$;
reset role;
select set_config('test.other',(public.register_statement_import('9a000000-0000-4000-8000-000000000001','9b000000-0000-4000-8000-000000000002','RUB','other.xlsx',repeat('f',64),current_setting('test.item')::jsonb,'[]',0,'ameria_xlsx_v1')->>'id'),true);
do $$ begin
 if exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.other')::uuid and c.is_internal_transfer) then raise exception 'Alfa rule affected another bank'; end if;
end $$;
insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,import_batch_id)
select '9a000000-0000-4000-8000-000000000001','9b000000-0000-4000-8000-000000000001',id,'expense','2026-10-01',20,'RUB',20,'RUB',
 'Внутрибанковский перевод между счетами, SYNTHETIC OLD','statement',current_setting('test.batch')::uuid
from public.categories where user_id='9a000000-0000-4000-8000-000000000001' and kind='expense' and name='Прочие расходы';
set local role authenticated;
do $$ begin
 if public.apply_alfa_own_transfer_pattern(true)<>1 then raise exception 'Incorrect Alfa history preview'; end if;
 if public.apply_alfa_own_transfer_pattern(false)<>1 then raise exception 'Alfa history not updated'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"9a000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$ begin
 if public.alfa_own_transfer_enabled() then raise exception 'Alfa opt-in leaked across users'; end if;
 begin perform public.apply_alfa_own_transfer_pattern(false); raise exception 'Applied Alfa without opt-in'; exception when insufficient_privilege then null; end;
end $$;
rollback;
