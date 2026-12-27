\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role)
values ('82000000-0000-4000-8000-000000000011','raif-dedup@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"82000000-0000-4000-8000-000000000011","role":"authenticated"}',true);
insert into public.accounts(id,user_id,name,account_type,bank_id,currency,statement_last4,initial_balance)
select '82000000-0000-4000-8000-000000000012',auth.uid(),'Test','card',id,'RUB','1234',0
from public.banks where code='raiffeisen_ru';

create function pg_temp.raif_row(n int, value int, tm text, label text, day text default '2026-12-06')
returns jsonb language sql as $$
 select jsonb_build_object('row_number',n,'transaction_date',day,'transaction_type',kind,
  'amount',abs(value),'account_amount',abs(value),'currency','RUB','category_id',id,
  'raw_description',label,'raw_data',jsonb_build_object('posting_date','2026-12-08','operation_time',tm))
 from public.categories where user_id=auth.uid()
 and kind=case when value<0 then 'expense' else 'income' end
 and name=case when value<0 then 'Прочие расходы' else 'Прочие доходы' end limit 1;
$$;

set local role authenticated;
do $$
declare event_id uuid; category uuid;
begin
 select id into category from public.categories where user_id=auth.uid() and kind='expense' and name='Прочие расходы' limit 1;
 event_id:=(public.ingest_notification_event(public.register_notification_device()->>'device_token',
  jsonb_build_object('event_key',repeat('7',64),'source','raiffeisen','kind','account_debit','amount','75',
   'currency','RUB','merchant','Списание','card_last4','1234','occurred_at','2026-12-06T09:00:45Z','time_source','notification'))->>'id')::uuid;
 perform public.create_notification_transaction(event_id,'82000000-0000-4000-8000-000000000012',category);
end $$;
reset role;
select set_config('test.first_batch',public.register_statement_import(auth.uid(),'82000000-0000-4000-8000-000000000012',
 'RUB','old.csv',repeat('1',64),jsonb_build_array(
 pg_temp.raif_row(2,-100,'08:00','Shop'),
 pg_temp.raif_row(3,-200,null,'Legacy'),
 pg_temp.raif_row(4,-150,'23:45','Night')
 ),'[]',0,'raiffeisen_csv_v1')->>'id',true);
set local role authenticated;
select public.confirm_statement_import(current_setting('test.first_batch')::uuid);
reset role;
select set_config('test.next_batch',public.register_statement_import(auth.uid(),'82000000-0000-4000-8000-000000000012',
 'RUB','new.csv',repeat('2',64),jsonb_build_array(
 pg_temp.raif_row(2,-100,'14:00','Other description'),
 pg_temp.raif_row(3,-100,'14:01','Shop'),
 pg_temp.raif_row(4,100,'08:00','Shop'),
 pg_temp.raif_row(5,-150,'00:01','Night','2026-12-07'),
 pg_temp.raif_row(6,-200,'09:00','Legacy'),
 pg_temp.raif_row(7,-75,'06:00','Payment from notification'),
 pg_temp.raif_row(8,-300,'18:00','Evening'),
 pg_temp.raif_row(9,-300,'13:00','Midday'),
 pg_temp.raif_row(10,-300,'08:00','Morning'),
 pg_temp.raif_row(11,-100,'02:10','Keep manually')
 ),'[]',0,'raiffeisen_csv_v1')->>'id',true);
set local role authenticated;
do $$
declare batch uuid:=current_setting('test.next_batch')::uuid; result jsonb;
begin
 if (select array_agg(row_number order by row_number) from public.import_item_details
     where batch_id=batch and duplicate_decision='skip' and candidate_signature=duplicate_signature)
     is distinct from array[2,7,9,11] then raise exception 'Incorrect automatic duplicate preview'; end if;
 if (select array_agg(row_number order by row_number) from public.import_item_details
     where batch_id=batch and candidate_count>0 and duplicate_decision is null)
     is distinct from array[6] then raise exception 'Only the legacy row should require review'; end if;
 perform public.resolve_import_duplicate((select id from public.import_items where batch_id=batch and row_number=6),'skip');
 perform public.resolve_import_duplicate((select id from public.import_items where batch_id=batch and row_number=11),'keep');
 result:=public.confirm_statement_import(batch);
 if result->>'imported_count' is distinct from '6' or result->>'duplicate_count' is distinct from '4'
    or not exists(select 1 from public.transactions where import_batch_id=batch and statement_time='02:10')
    or (select count(*) from public.transactions where user_id=auth.uid())<>10 then
  raise exception 'Incorrect Raiffeisen confirmation %',result;
 end if;
end $$;
rollback;
