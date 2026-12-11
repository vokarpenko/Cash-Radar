-- Run after the undo migration; the transaction leaves no test records.
begin;
insert into auth.users(id,email,aud,role) values
 ('9f000000-0000-4000-8000-000000000001','undo-a@example.test','authenticated','authenticated'),
 ('9f000000-0000-4000-8000-000000000002','undo-b@example.test','authenticated','authenticated');
insert into public.notification_devices(id,user_id,token_hash) values
 ('9f000000-0000-4000-8000-000000000003','9f000000-0000-4000-8000-000000000001',repeat('a',64));
insert into public.notification_events(id,user_id,device_id,event_key,source,kind,amount,currency,merchant,card_last4,occurred_at,time_source) values
 ('9f000000-0000-4000-8000-000000000004','9f000000-0000-4000-8000-000000000001','9f000000-0000-4000-8000-000000000003',repeat('b',64),'wallet','purchase',10,'AMD','Synthetic Shop','1234',now(),'notification');
select set_config('request.jwt.claims','{"sub":"9f000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare
  event_id constant uuid := '9f000000-0000-4000-8000-000000000004';
  old_token uuid;
  new_token uuid;
begin
  old_token := public.dismiss_notification_with_undo(event_id);
  if old_token is null or public.dismiss_notification_with_undo(event_id) is not null then
    raise exception 'First dismissal or duplicate check failed';
  end if;
  perform set_config('request.jwt.claims','{"sub":"9f000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
  if public.restore_dismissed_notification(event_id, old_token) then
    raise exception 'Another user restored the notification';
  end if;
  perform set_config('request.jwt.claims','{"sub":"9f000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
  if not public.restore_dismissed_notification(event_id, old_token) then
    raise exception 'Owner could not restore';
  end if;
  new_token := public.dismiss_notification_with_undo(event_id);
  if new_token is null or new_token = old_token or public.restore_dismissed_notification(event_id, old_token) then
    raise exception 'Stale undo restored a newer dismissal';
  end if;
  if not public.restore_dismissed_notification(event_id, new_token) then
    raise exception 'Owner could not restore second dismissal';
  end if;
end;
$$;
rollback;
