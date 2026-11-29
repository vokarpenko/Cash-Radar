\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('96000000-0000-4000-8000-000000000001','arca-synthetic@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,initial_balance)
select '97000000-0000-4000-8000-000000000001','96000000-0000-4000-8000-000000000001','ACBA','bank',id,'AMD',0 from public.banks where code='acba_am';
insert into public.category_rules(user_id,kind,match_type,pattern,category_id,priority)
select '96000000-0000-4000-8000-000000000001','expense','merchant_exact','Synthetic merchant',id,100
from public.categories where user_id='96000000-0000-4000-8000-000000000001' and kind='expense' and name='Продукты';
select set_config('test.arca.batch',(public.register_statement_import(
 '96000000-0000-4000-8000-000000000001','97000000-0000-4000-8000-000000000001','AMD','arca.xlsx',repeat('c',64),
 jsonb_build_array(jsonb_build_object('row_number',27,'transaction_date','2026-11-02','transaction_type','expense','amount','50','currency','AMD','account_amount','50',
 'category_id',(select id from public.categories where user_id='96000000-0000-4000-8000-000000000001' and kind='expense' and name='Прочие расходы'),
 'raw_description','Synthetic purchase · Synthetic merchant','raw_data',jsonb_build_object('AD','- 2.50','Z','Synthetic merchant','_cashradar_merchant','Synthetic merchant'))),
 '[]',0,'acba_xlsx_v1')->>'id'),true);
do $$ begin
 if not exists(select 1 from public.import_items i join public.categories c on c.id=i.category_id
  where i.batch_id=current_setting('test.arca.batch')::uuid and i.merchant_name='Synthetic merchant'
    and i.raw_data->>'AD'='- 2.50' and c.name='Продукты' and i.categorization_source='rule')
 then raise exception 'ARCA merchant or original fee was not preserved'; end if;
end $$;
rollback;
