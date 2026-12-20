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
 wallet jsonb := jsonb_build_object('event_key',repeat('a',64),'source','wallet','kind','purchase','amount','11041.20','currency','AMD','merchant','SYNTHETIC SHOP','card_last4','1234','occurred_at','2026-12-01T10:00:00Z','time_source','notification');
 bank jsonb := wallet || jsonb_build_object('event_key',repeat('b',64),'source','acba','merchant','SYNTHETIC SHOP, ESP','occurred_at','2026-12-01T10:55:00Z');
 first_id text; result jsonb;
begin
 first_id:=public.ingest_notification_event(token,wallet)->>'id';
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('c',64),'occurred_at','2026-12-01T10:55:00Z'));
 if result->>'id'<>first_id or not (result->>'duplicate')::boolean then raise exception 'Repeated Wallet was not collapsed'; end if;
 if exists(select 1 from public.notification_event_aliases where event_id=first_id::uuid and source='acba') then raise exception 'Wallet repeat misidentified as bank'; end if;
 result:=public.ingest_notification_event(token,bank);
 if result->>'id'<>first_id or not (result->>'duplicate')::boolean then raise exception 'Wallet first was not paired'; end if;
 if public.ingest_notification_event(token,bank)->>'id'<>first_id then raise exception 'Alias retry lost'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('d',64),'occurred_at','2026-12-01T14:00:00Z'));
 if (result->>'duplicate')::boolean then raise exception 'Four-hour boundary was collapsed'; end if;
 -- Bank first, including multiple deliveries, then Wallet.
 bank:=bank || jsonb_build_object('event_key',repeat('e',64),'amount','200');
 first_id:=public.ingest_notification_event(token,bank)->>'id';
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('f',64),'amount','200'));
 if result->>'id'<>first_id or not (result->>'duplicate')::boolean then raise exception 'Bank first was not paired'; end if;
 if not public.notification_has_wallet(first_id::uuid) then raise exception 'Wallet alias not recognized'; end if;
 result:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('1',64),'amount','200'));
 if result->>'id'<>first_id then raise exception 'Bank repeat of paired purchase was not collapsed'; end if;
 -- Different card, merchant, amount, currency or purchase kind remains independent.
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('2',64),'card_last4','4321'));
 if (result->>'duplicate')::boolean then raise exception 'Different card was collapsed'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('3',64),'merchant','OTHER SHOP'));
 if (result->>'duplicate')::boolean then raise exception 'Different merchant was collapsed'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('4',64),'currency','USD'));
 if (result->>'duplicate')::boolean then raise exception 'Different currency was collapsed'; end if;
 -- Standalone ACBA purchases do not collapse each other without Wallet evidence.
 first_id:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('5',64),'amount','400'))->>'id';
 result:=public.ingest_notification_event(token,bank || jsonb_build_object('event_key',repeat('6',64),'amount','400'));
 if (result->>'duplicate')::boolean then raise exception 'Bank-only purchases were collapsed'; end if;
 result:=public.ingest_notification_event(token,wallet || jsonb_build_object('event_key',repeat('7',64),'amount','400'));
 if (result->>'duplicate')::boolean then raise exception 'Ambiguous purchases were collapsed'; end if;
end $$;
rollback;
