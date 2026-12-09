\set ON_ERROR_STOP on
begin;

-- These synthetic rows are rolled back. Age the challenge using PostgreSQL
-- time without changing the phone clock or waiting out a full minute.
do $$
declare
  owner_id uuid := gen_random_uuid();
  anchor_id uuid := gen_random_uuid();
  device_id uuid := gen_random_uuid();
  issued jsonb;
  args jsonb;
begin
  insert into auth.users (id, email, email_confirmed_at)
    values (owner_id, 'fast-expiry-' || owner_id || '@example.test', clock_timestamp());
  begin
    insert into auth.identities (provider_id, user_id, provider, identity_data)
      values (gen_random_uuid()::text, owner_id, 'custom:cashradar-fast-login', '{}'::jsonb);
    raise exception 'Mismatched OIDC subject was linked';
  exception when raise_exception then
    if sqlerrm <> 'Fast login identity is unavailable' then raise; end if;
  end;
  insert into auth.sessions (id, user_id) values (anchor_id, owner_id);
  insert into private.fast_login_devices (id, owner, anchor_session, pin_key, verifier)
    values (device_id, owner_id, anchor_id, 'synthetic-key', decode(repeat('ff', 32), 'hex'));

  args := jsonb_build_object('device', device_id, 'operation', 'pin', 'nonce', 'synthetic');
  issued := public.cash_radar_fast_login('challenge', args);
  if issued->>'challenge' is null then raise exception 'Challenge missing'; end if;
  args := args || jsonb_build_object('challenge', issued->>'challenge', 'verifier', repeat('ff', 32));
  update private.fast_login_challenges set expires_at = clock_timestamp() - interval '1 second'
    where id = (issued->>'challenge')::uuid;
  if (public.cash_radar_fast_login('proof', args)->>'code') <> 'expired'
    or (public.cash_radar_fast_login('complete', args)->>'code') <> 'expired'
  then raise exception 'Expired challenge was accepted'; end if;
  if exists (select 1 from private.fast_login_devices where id = device_id and (failures <> 0 or pending is not null))
    then raise exception 'Expiry affected the PIN counter or authorized a grant'; end if;

  update auth.users set banned_until = clock_timestamp() + interval '1 hour' where id = owner_id;
  if exists (select 1 from private.fast_login_devices where id = device_id)
    or exists (select 1 from auth.sessions where id = anchor_id)
  then raise exception 'Account ban left a registration or an anchor session'; end if;
  if public.cash_radar_fast_login('challenge', args)->>'code' <> 'unavailable'
    then raise exception 'Account ban did not stop challenge issuance'; end if;

  update auth.users set banned_until = null where id = owner_id;
  insert into auth.sessions (id, user_id) values (anchor_id, owner_id);
  insert into private.fast_login_devices (id, owner, anchor_session, pin_key, verifier)
    values (device_id, owner_id, anchor_id, 'synthetic-key', decode(repeat('ff', 32), 'hex'));
  delete from auth.users where id = owner_id;
  if exists (select 1 from private.fast_login_devices where id = device_id)
    or exists (select 1 from auth.sessions where id = anchor_id)
  then raise exception 'Account deletion left a registration or an anchor session'; end if;
end;
$$;

rollback;
