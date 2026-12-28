-- Security Baseline 001, file 03: tell the owner about unusual sign-ins.
-- NOT APPLIED. Applying it to the live database needs RDCM's yes.
-- Additive and re-runnable. Needs: schema.sql, file 02 (security_attempts, pinned_factor_ids). Uses pg_cron (already on).
--
-- What it changes: every 5 minutes a database job looks at the owner account only and writes an alert when
--   * the owner signs in from a device it has not seen before (browser + network, kept only as a SHA-256 fingerprint),
--   * a verified authenticator appears that RDCM did not pin (someone may have added their own),
--   * 3 or more wrong recovery codes are tried within an hour, or a recovery code is used.
-- Each alert goes to the owner's bell in the app (template security_alert, no personal data in it) and to
-- public.owner_security_alerts, which only the owner (2-step) can read through admin_security_alerts().
-- The first run learns the devices the owner already uses, without alerts.
-- Limit: Supabase does not keep failed PASSWORD sign-ins in the database, so a burst of wrong passwords cannot be seen
-- here. Supabase's own per-address sign-in limits and the CAPTCHA setting (RDCM's step) cover that part.

create table if not exists public.owner_security_state (
  id int primary key default 1 check (id = 1),
  last_check timestamptz
);
insert into public.owner_security_state(id) values (1) on conflict (id) do nothing;

create table if not exists public.owner_known_devices (
  fingerprint bytea primary key,
  first_seen timestamptz not null default now()
);

create table if not exists public.owner_security_alerts (
  id bigserial primary key,
  at timestamptz not null default now(),
  kind text not null check (kind in ('new_device_signin', 'unpinned_authenticator', 'recovery_code_tries', 'recovery_code_used')),
  ref text,                     -- what the alert is about (session id, factor id), so it is raised once
  details jsonb not null default '{}',
  unique (kind, ref)
);
alter table public.owner_security_state enable row level security;
alter table public.owner_known_devices enable row level security;
alter table public.owner_security_alerts enable row level security;
revoke all on public.owner_security_state, public.owner_known_devices, public.owner_security_alerts from public, anon, authenticated, service_role;
revoke all on sequence public.owner_security_alerts_id_seq from public, anon, authenticated, service_role;

create or replace function public._owner_alert(p_kind text, p_ref text, p_details jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_new bigint;
begin
  insert into public.owner_security_alerts(kind, ref, details) values (p_kind, p_ref, coalesce(p_details, '{}'))
    on conflict (kind, ref) do nothing returning id into v_new;
  if v_new is null then return; end if; -- already raised
  insert into public.notifications(user_id, channel, template, payload, status)
    select a.user_id, 'inapp', 'security_alert', jsonb_build_object('kind', p_kind), 'sent'
      from public.admins a join public.profiles p on p.id = a.user_id;
  insert into public.audit_log(actor, action, entity, entity_id, details) values (null, 'security_alert', 'owner_security_alerts', v_new::text, jsonb_build_object('kind', p_kind));
end $$;

create or replace function public._device_fingerprint(p_agent text, p_ip inet) returns bytea
language sql immutable set search_path = public as $$
  select sha256(convert_to(coalesce(p_agent, '') || '|' ||
    coalesce(network(set_masklen(p_ip, case when family(p_ip) = 4 then 24 else 48 end))::text, '-'), 'utf8'));
$$;

create or replace function public._owner_security_watch() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v_uid uuid; v_pins uuid[]; v_last timestamptz; v_learning boolean; s record; f record; v_fp bytea; v_n int := 0; v_tries int;
begin
  select user_id, pinned_factor_ids into v_uid, v_pins from public.admins limit 1;
  if v_uid is null then return jsonb_build_object('owner', false); end if;
  select last_check into v_last from public.owner_security_state where id = 1 for update;
  v_learning := v_last is null and not exists (select 1 from public.owner_known_devices);

  -- 1) owner sessions started since the last check
  for s in select id, created_at, user_agent, ip from auth.sessions
            where user_id = v_uid and created_at > coalesce(v_last, '-infinity'::timestamptz) order by created_at loop
    v_fp := public._device_fingerprint(s.user_agent, s.ip);
    if not exists (select 1 from public.owner_known_devices where fingerprint = v_fp) then
      insert into public.owner_known_devices(fingerprint) values (v_fp) on conflict do nothing;
      if not v_learning then
        perform public._owner_alert('new_device_signin', s.id::text, jsonb_build_object('at', s.created_at));
        v_n := v_n + 1;
      end if;
    end if;
  end loop;

  -- 2) a verified authenticator that is not pinned (only once RDCM has pinned his)
  if v_pins is not null then
    for f in select id, created_at from auth.mfa_factors
              where user_id = v_uid and status::text = 'verified' and not (id = any(v_pins)) loop
      perform public._owner_alert('unpinned_authenticator', f.id::text, jsonb_build_object('added', f.created_at));
      v_n := v_n + 1;
    end loop;
  end if;

  -- 3) recovery-code tries (records written by file 02)
  select count(*) into v_tries from public.security_attempts
   where bucket = 'recovery_code' and subject = v_uid and not ok and at > now() - interval '1 hour';
  if v_tries >= 3 then
    perform public._owner_alert('recovery_code_tries', 'hour:' || to_char(date_trunc('hour', now()), 'YYYYMMDDHH24'), jsonb_build_object('tries', v_tries));
    v_n := v_n + 1;
  end if;
  for f in select id, at from public.security_attempts
            where bucket = 'recovery_code' and subject = v_uid and ok and at > coalesce(v_last, now() - interval '1 day') loop
    perform public._owner_alert('recovery_code_used', 'attempt:' || f.id, jsonb_build_object('at', f.at));
    v_n := v_n + 1;
  end loop;

  update public.owner_security_state set last_check = now() where id = 1;
  return jsonb_build_object('owner', true, 'alerts', v_n, 'learning', v_learning);
end $$;

-- Owner reads alerts (2-step session or trusted device).
create or replace function public.admin_security_alerts(p_limit int default 50) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'at', at, 'kind', kind, 'details', details) order by at desc)
                     from (select * from public.owner_security_alerts order by at desc limit least(greatest(coalesce(p_limit, 50), 1), 200)) a), '[]'::jsonb);
end $$;

revoke all on function public._owner_alert(text, text, jsonb), public._device_fingerprint(text, inet), public._owner_security_watch(),
  public.admin_security_alerts(int) from public, anon, authenticated, service_role;
grant execute on function public.admin_security_alerts(int) to authenticated;

-- Every 5 minutes (free; pg_cron is already used by this project).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'owner-security-watch';
    perform cron.schedule('owner-security-watch', '*/5 * * * *', 'select public._owner_security_watch()');
  end if;
end $$;
