\set ON_ERROR_STOP on
begin;

insert into auth.users(id,email,aud,role) values
 ('9e000000-0000-4000-8000-000000000001','match-a@example.test','authenticated','authenticated'),
 ('9e000000-0000-4000-8000-000000000002','match-b@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,initial_balance) values
 ('9e000000-0000-4000-8000-000000000011','9e000000-0000-4000-8000-000000000001','Synthetic A','cash','AMD',1000),
 ('9e000000-0000-4000-8000-000000000012','9e000000-0000-4000-8000-000000000002','Synthetic B','cash','AMD',1000);

insert into public.import_batches
  (id,user_id,account_id,account_currency,original_filename,object_path,file_sha256,format,status,row_count,error_count)
select ('9e000000-0000-4000-8000-00000000002' || fixture.number)::uuid,
       a.user_id,a.id,a.currency,'synthetic.csv',a.user_id || '/' || repeat('f',64) || '.csv',
       repeat('f',64),'cashradar_csv_v1','completed',4,0
from (values (1,'9e000000-0000-4000-8000-000000000011'::uuid),
             (2,'9e000000-0000-4000-8000-000000000012'::uuid)) fixture(number,account_id)
join public.accounts a on a.id=fixture.account_id;

insert into public.transactions
  (id,user_id,account_id,category_id,transaction_type,transaction_date,amount,currency,
   account_amount,account_currency,raw_description,source,import_batch_id)
select ('9e000000-0000-4000-8000-00000000003' || fixture.number)::uuid,
       a.user_id,a.id,c.id,c.kind,fixture.activity_date,fixture.amount,fixture.currency,
       fixture.debit,a.currency,'Synthetic posting',fixture.source,
       case when fixture.source='statement' then b.id end
from (values
 (1,1,'expense',date '2026-01-05',2,'USD',100),
 (2,1,'expense',date '2026-01-05',115,'AMD',115),
 (3,1,'expense',date '2026-01-09',100,'AMD',100),
 (4,1,'income', date '2026-01-05',100,'AMD',100),
 (5,1,'expense',date '2026-01-05',100,'AMD',100),
 (6,2,'expense',date '2026-01-05',100,'AMD',100)
) as fixture_row(number,account_number,kind,activity_date,amount,currency,debit)
cross join lateral (
  select fixture_row.*,case when number=5 then 'manual' else 'statement' end as source
) fixture
join public.accounts a on a.id=('9e000000-0000-4000-8000-00000000001' || fixture.account_number)::uuid
join public.import_batches b on b.account_id=a.id
join lateral (
  select c.id,c.kind from public.categories c where c.user_id=a.user_id and c.kind=fixture.kind
  order by c.id limit 1
) c on true;

select set_config('request.jwt.claims','{"sub":"9e000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare
  token text := public.register_notification_device()->>'device_token';
  event jsonb := jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase',
    'amount','100','currency','AMD','merchant','Synthetic Shop','card_last4','1111',
    'occurred_at','2026-01-04T22:30:00Z','time_source','notification');
  event_id uuid;
  second_id uuid;
  posting constant uuid := '9e000000-0000-4000-8000-000000000031';
  version timestamptz;
  expected_balance numeric;
  matches uuid[];
begin
  event_id := (public.ingest_notification_event(token,event)->>'id')::uuid;
  second_id := (public.ingest_notification_event(token,event || jsonb_build_object('event_key',repeat('b',64),'occurred_at','2026-01-05T03:30:00Z'))->>'id')::uuid;
  perform set_config('test.notification_match_event',event_id::text,true);
  select array_agg(id), max(updated_at) filter (where id=posting)
    into matches,version from public.notification_match_candidates(event_id);
  if matches is distinct from array[posting,'9e000000-0000-4000-8000-000000000035'::uuid,
                                    '9e000000-0000-4000-8000-000000000032'::uuid]
     or not (select exact_amount from public.notification_match_candidates(event_id) where id=posting) then
    raise exception 'Incorrect candidates, ordering or account-currency match';
  end if;
  select current_balance::numeric into expected_balance from public.account_balances
    where id='9e000000-0000-4000-8000-000000000011';
  begin
    perform public.set_notification_match(event_id,posting,version - interval '1 second');
    raise exception 'Accepted a stale transaction';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.set_notification_match(event_id,'9e000000-0000-4000-8000-000000000036',version);
    raise exception 'Accepted a foreign transaction';
  exception when insufficient_privilege then null;
  end;

  perform public.set_notification_match(event_id,posting,version);
  perform public.set_notification_match(event_id,posting,version);
  perform public.set_notification_match(second_id,posting,version);
  if (select count(*) from public.notification_event_details where matched_transaction_id=posting) <> 2
     or exists(select 1 from public.notification_match_candidates(event_id))
     or public.dismiss_notification_event(event_id) then
    raise exception 'Links are missing or a linked event can be dismissed';
  end if;
  if (select current_balance::numeric from public.account_balances
      where id='9e000000-0000-4000-8000-000000000011') <> expected_balance then
    raise exception 'Linking changed the balance';
  end if;
  perform public.set_notification_match(event_id);
  if not exists(select 1 from public.notification_match_candidates(event_id)) then
    raise exception 'Unlinking did not restore the pending notification';
  end if;
  delete from public.transactions where id=posting;
  if not exists(select 1 from public.notification_event_details
      where id=second_id and matched_transaction_id is null and dismissed_at is null) then
    raise exception 'Deleting a posting did not restore the pending notification';
  end if;
end;
$$;

select set_config('request.jwt.claims','{"sub":"9e000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$
declare event_id uuid := current_setting('test.notification_match_event')::uuid;
begin
  if exists(select 1 from public.notification_match_candidates(event_id)) then
    raise exception 'A foreign notification exposed candidates';
  end if;
  begin
    perform public.set_notification_match(event_id);
    raise exception 'A foreign notification could be edited';
  exception when insufficient_privilege then null;
  end;
end;
$$;
rollback;
