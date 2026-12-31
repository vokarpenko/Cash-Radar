\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values
 ('fa000000-0000-4000-8000-000000000001','transfer@example.test','authenticated','authenticated'),
 ('fa000000-0000-4000-8000-000000000002','foreign@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,bank_id,account_type,currency,initial_balance)
select a.id::uuid,a.owner_id::uuid,b.code,b.id,'bank',a.currency,1000
from (values
 ('fa000000-0000-4000-8000-000000000010','fa000000-0000-4000-8000-000000000001','raiffeisen_ru','RUB'),
 ('fa000000-0000-4000-8000-000000000011','fa000000-0000-4000-8000-000000000001','acba_am','AMD'),
 ('fa000000-0000-4000-8000-000000000012','fa000000-0000-4000-8000-000000000001','ameria_am','AMD'),
 ('fa000000-0000-4000-8000-000000000013','fa000000-0000-4000-8000-000000000002','ameria_am','AMD')
) a(id,owner_id,code,currency) join public.banks b using(code);
select set_config('request.jwt.claims','{"sub":"fa000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare
  src uuid:='fa000000-0000-4000-8000-000000000010';
  acba uuid:='fa000000-0000-4000-8000-000000000011';
  ameria uuid:='fa000000-0000-4000-8000-000000000012';
  token text; payload jsonb; event_id uuid; debit uuid; existing_id uuid; category uuid;
begin
  token:=public.register_notification_device()->>'device_token';
  payload:=jsonb_build_object('event_key',repeat('1',64),'source','raiffeisen','kind','account_debit',
    'amount','100','currency','RUB','merchant','Перевод со счёта','card_last4','1234',
    'occurred_at','2026-10-01T08:00:00Z','time_source','notification');
  event_id:=(public.ingest_notification_event(token,payload)->>'id')::uuid;
  begin
    perform public.start_armenian_transfer(event_id,src,'fa000000-0000-4000-8000-000000000013','ameria_am');
    raise exception 'foreign account accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.start_armenian_transfer(event_id,src,ameria,'acba_am');
    raise exception 'mismatched bank accepted';
  exception when invalid_parameter_value then null; end;
  debit:=public.start_armenian_transfer(event_id,src,ameria,'ameria_am',4.21,now());
  if not exists(select 1 from public.pending_armenian_transfers() where debit_id=debit and rate='4.21')
    or (select current_balance::numeric from public.account_balances where id=src)<>900
    or (select current_balance::numeric from public.account_balances where id=ameria)<>1000
    or exists(select 1 from public.income_expense_transactions) then raise exception 'wrong pending balances'; end if;
  perform set_config('request.jwt.claims','{"sub":"fa000000-0000-4000-8000-000000000002"}',true);
  if exists(select 1 from public.pending_armenian_transfers()) then raise exception 'foreign transfer visible'; end if;
  begin
    perform public.finish_armenian_transfer(debit,420,'2026-10-02');
    raise exception 'foreign confirmation';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claims','{"sub":"fa000000-0000-4000-8000-000000000001"}',true);
  begin
    perform public.finish_armenian_transfer(debit,420,'2026-09-30');
    raise exception 'early credit accepted';
  exception when invalid_parameter_value then null; end;
  perform public.finish_armenian_transfer(debit,420.25,'2026-10-02');
  begin
    perform public.finish_armenian_transfer(debit,420.25,'2026-10-02');
    raise exception 'repeat confirmation';
  exception when invalid_parameter_value then null; end;
  if (select current_balance::numeric from public.account_balances where id=ameria)<>1420.25
    or exists(select 1 from public.income_expense_transactions)
    or exists(select 1 from public.pending_armenian_transfers())
    or not exists(select 1 from public.transfer_groups where armenian_transfer and debit_id=debit)
    then raise exception 'incorrect completed transfer'; end if;

  event_id:=(public.ingest_notification_event(token,payload||jsonb_build_object('event_key',repeat('2',64),'amount','150'))->>'id')::uuid;
  debit:=public.start_armenian_transfer(event_id,src,acba,'acba_am');
  select id into category from public.categories where kind='income' and is_internal_transfer limit 1;
  insert into public.transactions(account_id,category_id,transaction_type,transaction_date,amount,currency,account_amount,account_currency)
    values(acba,category,'income','2026-10-01',630,'AMD',630,'AMD') returning id into existing_id;
  begin
    perform public.finish_armenian_transfer(debit,630,'2026-10-01');
    raise exception 'duplicate silently accepted';
  exception when raise_exception then if sqlerrm<>'Possible duplicate transaction' then raise; end if; end;
  perform public.finish_armenian_transfer(debit,630,'2026-10-01',existing_id);
  if (select current_balance::numeric from public.account_balances where id=acba)<>1630 then raise exception 'double counted ACBA'; end if;
  event_id:=(public.ingest_notification_event(token,payload||jsonb_build_object('event_key',repeat('3',64),'amount','200'))->>'id')::uuid;
  debit:=public.start_armenian_transfer(event_id,src,acba,'acba_am');
  perform public.stop_armenian_transfer(debit);
  if exists(select 1 from public.pending_armenian_transfers()) or not exists(select 1 from public.transactions where id=debit) then
    raise exception 'stop must preserve the debit'; end if;
end $$;
reset role;
do $$
declare batch uuid; category uuid; rowdata jsonb;
begin
  select id into category from public.categories where user_id=auth.uid() and kind='income' and is_internal_transfer limit 1;
  rowdata:=jsonb_build_object('row_number',2,'transaction_date','2026-10-02','transaction_type','income','amount','420.25',
     'currency','AMD','account_amount','420.25','category_id',category,'raw_description','Transfer of own funds','raw_data','{}'::jsonb);
  batch:=(public.register_statement_import(auth.uid(),'fa000000-0000-4000-8000-000000000012','AMD','test.xlsx',
    repeat('a',64),jsonb_build_array(rowdata),'[]'::jsonb,0,'ameria_account_xlsx_v1')->>'id')::uuid;
  perform set_config('test.transfer_statement',batch::text,true);
  batch:=(public.register_statement_import(auth.uid(),'fa000000-0000-4000-8000-000000000012','AMD','day.xlsx',
    repeat('b',64),jsonb_build_array(rowdata||jsonb_build_object('transaction_date','2026-10-03')),'[]'::jsonb,0,'ameria_account_xlsx_v1')->>'id')::uuid;
  perform set_config('test.transfer_late',batch::text,true);
end $$;
set local role authenticated;
do $$
declare batch uuid:=current_setting('test.transfer_statement')::uuid; late_batch uuid:=current_setting('test.transfer_late')::uuid;
begin
  if not exists(select 1 from public.import_duplicate_candidates where batch_id=late_batch)
    or exists(select 1 from public.import_automatic_notification_matches where batch_id=late_batch)
    then raise exception 'date mismatch requires review'; end if;
  if not exists(select 1 from public.import_automatic_notification_matches where batch_id=batch)
    then raise exception 'unambiguous statement match missing'; end if;
  perform public.confirm_statement_import(batch);
  if (select current_balance::numeric from public.account_balances where id='fa000000-0000-4000-8000-000000000012')<>1420.25
    or not exists(select 1 from public.statement_import_matches(batch)) then raise exception 'statement doubled credit'; end if;
end $$;
rollback;
