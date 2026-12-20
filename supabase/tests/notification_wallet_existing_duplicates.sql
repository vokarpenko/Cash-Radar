\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('86100000-0000-4000-8000-000000000001','existing-pair@example.test','authenticated','authenticated');
select set_config('request.jwt.claims','{"sub":"86100000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select set_config('test.existing.device',public.register_notification_device()->>'device_id',true);
reset role;
insert into public.notification_events(id,user_id,device_id,event_key,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source,created_at,dismissed_at)
select v.id::uuid,'86100000-0000-4000-8000-000000000001',current_setting('test.existing.device')::uuid,repeat(v.key,64),v.source,'purchase',v.amount,'AMD','SYNTHETIC SHOP','1234',v.occurred::timestamptz,'notification',v.created::timestamptz,v.dismissed::timestamptz
from (values
 ('86100000-0000-4000-8000-000000000011','a','wallet',100,'2026-12-01 10:00+00','2026-12-01 10:00+00',null),
 ('86100000-0000-4000-8000-000000000012','b','wallet',100,'2026-12-01 10:55+00','2026-12-01 10:55+00',null),
 ('86100000-0000-4000-8000-000000000013','c','wallet',100,'2026-12-01 14:00+00','2026-12-01 14:00+00',null),
 ('86100000-0000-4000-8000-000000000014','d','wallet',200,'2026-12-01 10:00+00','2026-12-01 10:00+00',null),
 ('86100000-0000-4000-8000-000000000015','e','wallet',200,'2026-12-01 11:00+00','2026-12-01 11:00+00','2026-12-02 00:00+00')
) as v(id,key,source,amount,occurred,created,dismissed);
insert into public.notification_event_aliases(user_id,event_key,event_id,source) values
 ('86100000-0000-4000-8000-000000000001',repeat('f',64),'86100000-0000-4000-8000-000000000012','acba');
select private.reconcile_wallet_notification_duplicates();
do $$ begin
 if exists(select 1 from public.notification_events where id='86100000-0000-4000-8000-000000000012') then raise exception 'Existing Wallet duplicate remained'; end if;
 if (select count(*) from public.notification_event_aliases where event_id='86100000-0000-4000-8000-000000000011')<>2 then raise exception 'Event keys or bank source lost'; end if;
 if not exists(select 1 from public.notification_events where id='86100000-0000-4000-8000-000000000013') then raise exception 'Four-hour boundary lost'; end if;
 if not exists(select 1 from public.notification_events where id='86100000-0000-4000-8000-000000000015' and dismissed_at is not null) then raise exception 'Dismissed notification changed'; end if;
end $$;
rollback;
