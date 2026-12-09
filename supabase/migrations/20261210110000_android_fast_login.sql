-- The public RPC is an internal Edge Function interface, not a client API.
create table private.fast_login_devices (
  id uuid primary key,
  owner uuid not null references auth.users(id) on delete cascade,
  anchor_session uuid not null,
  active_session uuid,
  pin_key text not null,
  biometric_key text,
  verifier bytea not null check (octet_length(verifier) = 32),
  failures integer not null default 0 check (failures between 0 and 5),
  version integer not null default 1,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '30 days',
  pending uuid,
  pending_until timestamptz,
  check (biometric_key is distinct from pin_key)
);
create index fast_login_devices_owner on private.fast_login_devices (owner);

create table private.fast_login_challenges (
  id uuid primary key default gen_random_uuid(),
  device uuid not null,
  owner uuid not null references auth.users(id) on delete cascade,
  caller_session uuid,
  operation text not null check (operation in (
    'enroll', 'pin', 'biometric', 'change-pin', 'enable-biometric', 'disable-biometric'
  )),
  version integer not null,
  nonce text not null,
  expires_at timestamptz not null default clock_timestamp() + interval '60 seconds'
);
create index fast_login_challenges_device on private.fast_login_challenges (device);
create index fast_login_challenges_owner on private.fast_login_challenges (owner);
alter table private.fast_login_devices enable row level security;
alter table private.fast_login_challenges enable row level security;
revoke all on private.fast_login_devices, private.fast_login_challenges
  from public, anon, authenticated, service_role;

create function private.fast_login_live_session(p_user uuid, p_session uuid)
returns boolean language sql set search_path = '' as $$
  select exists (
    select 1 from auth.sessions s where s.id = p_session and s.user_id = p_user
      and (s.not_after is null or s.not_after > clock_timestamp())
  );
$$;

create function private.fast_login_eligible(p_user uuid)
returns boolean language sql set search_path = '' as $$
  select exists (
    select 1 from auth.users u where u.id = p_user and u.email_confirmed_at is not null
      and u.email <> '' and not u.is_sso_user and not u.is_anonymous and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= clock_timestamp())
      and not exists (
        select 1 from auth.mfa_factors f where f.user_id = u.id and f.status = 'verified'
      )
  );
$$;

-- An OIDC assertion must only link to the existing account with this UUID.
-- This also rolls back a tentative signup or an email-based link to another user.
create function private.fast_login_guard_identity()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.provider = 'custom:cashradar-fast-login'
    and (new.provider_id <> new.user_id::text or not private.fast_login_eligible(new.user_id))
  then
    raise exception 'Fast login identity is unavailable';
  end if;
  return new;
end;
$$;
-- Runs as the migration owner so Auth never needs direct privileges in private.
alter function private.fast_login_guard_identity() security definer;
create trigger cash_radar_fast_login_guard_identity
  before insert or update of provider, provider_id, user_id on auth.identities
  for each row execute function private.fast_login_guard_identity();

create function private.fast_login_revoke_owner(p_user uuid, during_mfa boolean default false)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from private.fast_login_devices where owner = p_user order by id for update;
  delete from private.fast_login_challenges where owner = p_user;
  if during_mfa then
    -- Auth may still be upgrading the current session inside this transaction.
    update auth.sessions s set not_after = clock_timestamp()
      from private.fast_login_devices d
      where d.owner = p_user and s.id = d.active_session and s.user_id = p_user;
  else
    delete from auth.sessions s using private.fast_login_devices d
      where d.owner = p_user and s.id in (d.active_session, d.anchor_session) and s.user_id = p_user;
  end if;
  delete from private.fast_login_devices where owner = p_user;
end;
$$;

create function private.fast_login_on_user_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.encrypted_password is distinct from new.encrypted_password
    or old.email is distinct from new.email
    or old.email_confirmed_at is distinct from new.email_confirmed_at
    or old.banned_until is distinct from new.banned_until
    or old.deleted_at is distinct from new.deleted_at
  then
    perform private.fast_login_revoke_owner(new.id);
  end if;
  return new;
end;
$$;
create trigger cash_radar_fast_login_on_user_change
  after update of encrypted_password, email, email_confirmed_at, banned_until, deleted_at on auth.users
  for each row execute function private.fast_login_on_user_change();

create function private.fast_login_on_mfa()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'verified' and (tg_op = 'INSERT' or old.status <> new.status) then
    perform private.fast_login_revoke_owner(new.user_id, true);
  end if;
  return new;
end;
$$;
create trigger cash_radar_fast_login_on_mfa
  after insert or update of status on auth.mfa_factors
  for each row execute function private.fast_login_on_mfa();

create function public.cash_radar_fast_login(action text, args jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  d private.fast_login_devices;
  c private.fast_login_challenges;
  device_id uuid := (args->>'device')::uuid;
  owner_id uuid := (args->>'owner')::uuid;
  caller_id uuid := (args->>'caller')::uuid;
  challenge_id uuid := (args->>'challenge')::uuid;
  session_id uuid := (args->>'session')::uuid;
  purpose text := args->>'operation';
  management boolean := purpose in ('enroll', 'change-pin', 'enable-biometric', 'disable-biometric');
  unavailable constant jsonb := '{"code":"unavailable"}';
  expired constant jsonb := '{"code":"expired"}';
  comparison integer := 0;
  candidate bytea;
  result jsonb;
begin
  if action in ('list', 'revoke') or management then
    if not private.fast_login_live_session(owner_id, caller_id) then
      return '{"code":"ordinary_login_required"}';
    end if;
    if exists (select 1 from auth.mfa_factors f where f.user_id = owner_id and f.status = 'verified')
      and (management or not exists (
        select 1 from auth.sessions s where s.id = caller_id and s.aal = 'aal2'
      ))
    then
      return '{"code":"mfa_required"}';
    end if;
  end if;

  if action = 'list' then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'createdAt', x.created_at,
      'biometric', x.biometric_key is not null) order by x.created_at desc), '[]'::jsonb)
    into result from private.fast_login_devices x
    where x.owner = owner_id and x.expires_at > clock_timestamp()
      and private.fast_login_live_session(x.owner, x.anchor_session);
    return jsonb_build_object('devices', result);
  end if;

  -- A row lock serializes challenges, rate limits, device changes and issuance.
  -- Enrollment also locks the owner so password changes and device caps are atomic.
  if purpose = 'enroll' and action in ('challenge', 'complete') then
    perform 1 from auth.users where id = owner_id for update;
  end if;
  if action in ('challenge', 'complete', 'finalize', 'revoke') then
    select * into d from private.fast_login_devices where id = device_id for update;
  else
    select * into d from private.fast_login_devices where id = device_id;
  end if;

  if action = 'revoke' then
    if d.owner = owner_id then
      delete from private.fast_login_challenges where device = d.id;
      delete from private.fast_login_devices where id = d.id;
      delete from auth.sessions s where s.id in (d.anchor_session, d.active_session) and s.user_id = owner_id;
    end if;
    return '{"ok":true}';
  end if;

  if purpose = 'enroll' then
    if d.id is not null or not private.fast_login_eligible(owner_id) then return unavailable; end if;
  else
    if d.id is null or (management and d.owner <> owner_id)
      or d.expires_at <= clock_timestamp()
      or not private.fast_login_live_session(d.owner, d.anchor_session)
      or not private.fast_login_eligible(d.owner)
    then return unavailable; end if;
    owner_id := d.owner;
  end if;

  if action = 'challenge' then
    if purpose = 'biometric' and d.biometric_key is null then return unavailable; end if;
    if purpose = 'pin' and d.failures = 5 then return '{"code":"pin_locked"}'; end if;
    delete from private.fast_login_challenges x
      where x.owner = owner_id and x.expires_at <= clock_timestamp();
    if (select count(*) from private.fast_login_challenges x where x.owner = owner_id) >= 24 then
      return '{"code":"try_later"}';
    end if;
    insert into private.fast_login_challenges (device, owner, caller_session, operation, version, nonce)
    values (device_id, owner_id, caller_id, purpose, coalesce(d.version, 0), args->>'nonce')
    returning * into c;
    return jsonb_build_object('challenge', c.id, 'nonce', c.nonce);
  end if;

  if action = 'finalize' then
    if d.pending is distinct from challenge_id or d.pending_until <= clock_timestamp()
      or not private.fast_login_live_session(d.owner, session_id)
    then return unavailable; end if;
    delete from auth.sessions s where s.id = d.active_session and s.user_id = d.owner;
    update private.fast_login_devices set active_session = session_id, pending = null, pending_until = null
      where id = device_id;
    return '{"ok":true}';
  end if;

  if action = 'abandon' then
    update private.fast_login_devices set pending = null, pending_until = null
      where id = device_id and pending = challenge_id;
    return '{"ok":true}';
  end if;

  if action not in ('proof', 'complete') then return unavailable; end if;
  if action = 'proof' then
    select * into c from private.fast_login_challenges x where x.id = challenge_id;
  else
    delete from private.fast_login_challenges x
      where x.id = challenge_id and x.device = device_id and x.operation = purpose
        and x.owner = owner_id and x.caller_session is not distinct from caller_id
        and x.expires_at > clock_timestamp() and x.version = coalesce(d.version, 0)
      returning * into c;
  end if;

  if c.id is null or c.device <> device_id or c.operation <> purpose or c.owner <> owner_id
    or c.caller_session is distinct from caller_id or c.expires_at <= clock_timestamp()
    or c.version <> coalesce(d.version, 0)
  then return expired; end if;

  if action = 'proof' then
    return jsonb_build_object('nonce', c.nonce, 'pinKey', d.pin_key, 'biometricKey', d.biometric_key);
  end if;

  if purpose = 'enroll' then
    if not private.fast_login_live_session(owner_id, caller_id)
      or not private.fast_login_live_session(owner_id, session_id)
      or (select count(*) from private.fast_login_devices x where x.owner = owner_id
          and x.expires_at > clock_timestamp()
          and private.fast_login_live_session(x.owner, x.anchor_session)) >= 10
    then return unavailable; end if;
    insert into private.fast_login_devices (id, owner, anchor_session, pin_key, biometric_key, verifier)
      values (device_id, owner_id, session_id, args->>'pinKey', args->>'biometricKey', decode(args->>'verifier', 'hex'));
    return '{"ok":true}';
  end if;

  if management then
    if not private.fast_login_live_session(owner_id, session_id) then return unavailable; end if;
    update private.fast_login_devices set
      verifier = case when purpose = 'change-pin' then decode(args->>'verifier', 'hex') else verifier end,
      failures = case when purpose = 'change-pin' then 0 else failures end,
      biometric_key = case when purpose = 'enable-biometric' then args->>'biometricKey'
        when purpose = 'disable-biometric' then null else biometric_key end,
      version = version + 1, pending = null, pending_until = null
      where id = device_id;
    return '{"ok":true}';
  end if;

  if purpose = 'pin' then
    if d.failures = 5 then return '{"code":"pin_locked"}'; end if;
    candidate := decode(args->>'verifier', 'hex');
    if candidate is null or octet_length(candidate) <> 32 then return unavailable; end if;
    for i in 0..31 loop
      comparison := comparison | (get_byte(candidate, i) # get_byte(d.verifier, i));
    end loop;
    if comparison <> 0 then
      update private.fast_login_devices set failures = failures + 1 where id = device_id;
      return case when d.failures = 4 then '{"code":"pin_locked"}'::jsonb else '{"code":"invalid_pin"}'::jsonb end;
    end if;
  end if;

  if d.pending_until > clock_timestamp() then return '{"code":"try_later"}'; end if;
  update private.fast_login_devices set pending = c.id, pending_until = clock_timestamp() + interval '30 seconds',
    failures = case when purpose = 'pin' then 0 else failures end
    where id = device_id;
  return (select jsonb_build_object('owner', owner_id, 'email', u.email) from auth.users u where u.id = owner_id);
end;
$$;

revoke all on function public.cash_radar_fast_login(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.cash_radar_fast_login(text, jsonb) to service_role;
revoke all on function private.fast_login_live_session(uuid, uuid), private.fast_login_eligible(uuid),
  private.fast_login_guard_identity(), private.fast_login_revoke_owner(uuid, boolean),
  private.fast_login_on_user_change(), private.fast_login_on_mfa()
  from public, anon, authenticated, service_role;
