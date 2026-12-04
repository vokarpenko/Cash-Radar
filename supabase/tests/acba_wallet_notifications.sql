\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('86000000-0000-4000-8000-000000000001','pair@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"86000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select set_config('test.pair.token',public.register_notification_device()->>'device_token',true);
reset role;
do $$
declare
 token text := current_setting('test.pair.token');
 wallet jsonb := jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','11041.20','currency','AMD','merchant','SYNTHETIC SHOP','card_last4','1234','occurred_at',now()::text,'time_source','notification');
 bank jsonb := wallet || jsonb_build_object('event_key',repeat('b',64),'source','acba','merchant','SYNTHETIC SHOP, ESP','occurred_at',(now()+interval '1 minute')::text);
 first_id text; result jsonb;
begin
 first_id:=public.ingest_notification_event(token,wallet)->>'id';
 result:=public.ingest_notification_event(token,bank);
 if result->>'id'<>first_id or not (result->>'duplicate')::boolean then raise exception 'Wallet first was not paired'; end if;
 if public.ingest_notification_event(token,bank)->>'id'<>first_id then raise exception 'Alias retry lost'; end if;
 -- A second identical transaction cannot consume the first pair again.
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('c',64)));
 if (result->>'duplicate')::boolean then raise exception 'Separate purchase was collapsed'; end if;
 result:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('d',64)));
 if not (result->>'duplicate')::boolean then raise exception 'Second pair was not matched'; end if;
 -- Bank first and an unrelated card and merchant remain independent.
 bank:=bank || jsonb_build_object('event_key',repeat('e',64),'amount','200');
 first_id:=public.ingest_notification_event(token,bank)->>'id';
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('f',64),'amount','200'));
 if result->>'id'<>first_id or not (result->>'duplicate')::boolean then raise exception 'Bank first was not paired'; end if;
 result:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('1',64),'amount','300'));
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('2',64),'amount','300','card_last4','4321'));
 if (result->>'duplicate')::boolean then raise exception 'Different card was collapsed'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('3',64),'amount','300','merchant','OTHER SHOP'));
 if (result->>'duplicate')::boolean then raise exception 'Different merchant was collapsed'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('4',64),'amount','300','occurred_at',(now()+interval '7 minutes')::text));
 if (result->>'duplicate')::boolean then raise exception 'Different time was collapsed'; end if;
 -- Two possible partners are ambiguous, so neither is silently consumed.
 perform public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('5',64),'amount','400'));
 perform public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('6',64),'amount','400'));
 result:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('7',64),'amount','400'));
 if (result->>'duplicate')::boolean then raise exception 'Ambiguous purchases were collapsed'; end if;
end $$;
rollback;
