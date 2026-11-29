\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('99000000-0000-4000-8000-000000000001','optin-a@example.test','authenticated','authenticated'),
 ('99000000-0000-4000-8000-000000000002','optin-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '99100000-0000-4000-8000-000000000001','99000000-0000-4000-8000-000000000001','ACBA','bank',id,'AMD',0 from public.banks where code='acba_am';
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '99100000-0000-4000-8000-000000000002','99000000-0000-4000-8000-000000000001','Ameria','bank',id,'AMD',0 from public.banks where code='ameria_am';
select set_config('test.item',jsonb_build_array(jsonb_build_object('row_number',26,'transaction_date','2026-11-01',
 'transaction_type','income','amount','100','currency','AMD','account_amount','100',
 'category_id',(select id from public.categories where user_id='99000000-0000-4000-8000-000000000001' and kind='income' and name='Прочие доходы'),
 'raw_description','Փոխանցում հաշվին (մոբայլ բանկինգ 123456)',
 'raw_data',jsonb_build_object('X','Փոխանցում հաշվին (մոբայլ բանկինգ 123456)')))::text,true);
select set_config('test.batch',(public.register_statement_import('99000000-0000-4000-8000-000000000001','99100000-0000-4000-8000-000000000001','AMD','test.xlsx',repeat('e',64),current_setting('test.item')::jsonb,'[]',0,'acba_xlsx_v1')->>'id'),true);
do $$ begin
 if exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.batch')::uuid and c.is_internal_transfer) then raise exception 'Recognition enabled without consent'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"99000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select public.set_acba_own_transfer_enabled(true);
select public.reapply_import_categories(current_setting('test.batch')::uuid);
do $$ begin
 if not exists(select 1 from public.import_item_details i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.batch')::uuid and c.is_internal_transfer) then raise exception 'ACBA pattern did not classify'; end if;
end $$;
select public.set_acba_own_transfer_enabled(false);
select public.reapply_import_categories(current_setting('test.batch')::uuid);
do $$ begin
 if exists(select 1 from public.import_item_details i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.batch')::uuid and c.is_internal_transfer) then raise exception 'Disabled ACBA rule remained active after reapply'; end if;
end $$;
select public.set_acba_own_transfer_enabled(true);
select public.reapply_import_categories(current_setting('test.batch')::uuid);
select public.confirm_statement_import(current_setting('test.batch')::uuid);
do $$ begin
 if exists(select 1 from public.monthly_analytics_activity('2026-11-01')) then raise exception 'ACBA own transfer counted'; end if;
 if (select current_balance::numeric from public.account_balances where name='ACBA')<>100 then raise exception 'Own transfer did not affect balance'; end if;
end $$;
reset role;
-- Identical text at another bank must not be recategorized by the ACBA opt-in.
select set_config('test.other',(public.register_statement_import('99000000-0000-4000-8000-000000000001','99100000-0000-4000-8000-000000000002','AMD','other.xlsx',repeat('f',64),current_setting('test.item')::jsonb,'[]',0,'ameria_xlsx_v1')->>'id'),true);
insert into public.transactions(user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency,raw_description,source,import_batch_id)
select '99000000-0000-4000-8000-000000000001',a.id,c.id,'income','2026-10-01',20,'AMD',20,'AMD',
 'Փոխանցում հաշվին (մոբայլ բանկինգ 444444)','statement',
 case when a.name='ACBA' then current_setting('test.batch')::uuid else current_setting('test.other')::uuid end
from public.accounts a join public.categories c on c.user_id=a.user_id and c.kind='income' and c.name='Прочие доходы'
where a.user_id='99000000-0000-4000-8000-000000000001' and a.name in ('ACBA','Ameria');
set local role authenticated;
do $$ begin
 if public.apply_acba_own_transfer_pattern(true)<>1 then raise exception 'Incorrect ACBA history preview'; end if;
 if public.apply_acba_own_transfer_pattern(false)<>1 then raise exception 'ACBA history not applied'; end if;
 if not exists(select 1 from public.transaction_details t join public.categories c on c.id=t.category_id where t.account_name='Ameria' and t.raw_description like 'Փոխանցում%' and not c.is_internal_transfer) then raise exception 'Other bank history was changed'; end if;
end $$;
reset role;
do $$ begin
 if exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id where i.batch_id=current_setting('test.other')::uuid and c.is_internal_transfer) then raise exception 'ACBA rule affected another bank'; end if;
end $$;
select set_config('request.jwt.claims','{"sub":"99000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
do $$ begin
 if public.acba_own_transfer_enabled() then raise exception 'Opt-in leaked across users'; end if;
 begin perform public.apply_acba_own_transfer_pattern(false); raise exception 'Applied without opt-in'; exception when insufficient_privilege then null; end;
end $$;
rollback;
