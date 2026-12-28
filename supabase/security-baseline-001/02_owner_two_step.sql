-- Security Baseline 001, file 02: owner two-step hardening, recovery codes and attempt limits.
-- NOT APPLIED. Applying it to the live database needs RDCM's yes.
-- Additive and re-runnable. Needs: schema.sql, trusted_device.sql (both live), file 01 recommended first.
--
-- Why: today owner powers need a session that passed an authenticator code (aal2). But Supabase lets a signed-in
-- account add a NEW authenticator when it has no verified one, so anyone who learns the owner password while the owner
-- has no verified authenticator can add their own and become owner. (Live check 2026-12-28: the owner account had one
-- authenticator, not verified, and no recovery codes.)
--
-- What it changes:
--   1) Pinned authenticators. public.admins gets pinned_factor_ids. Once RDCM pins his authenticator (one line in the
--      Supabase SQL editor, see the end of this file), owner powers need: owner account AND every verified authenticator
--      on the account is a pinned one AND (2-step session OR trusted device). An authenticator someone else adds is not
--      pinned, so owner powers switch OFF for everyone until RDCM removes it and pins again (fail safe), and file 03
--      raises an alert. While nothing is pinned, behaviour is exactly as today.
--   2) Recovery codes. 10 one-time codes, only their SHA-256 hash is stored. Made only from a real 2-step session with
--      pinned authenticators (never from a trusted device). Password + one unused code gives a 24-hour trusted device,
--      so a lost phone does not lock RDCM out. Each use is logged.
--   3) Attempt limits. public.security_attempts records each recovery-code try; 5 wrong tries in an hour locks the
--      account's recovery codes for that hour. Wrong tries are returned (not raised) so the record is kept.
--   Nothing here is readable by the app: RLS on, no policies, no grants.

alter table public.admins add column if not exists pinned_factor_ids uuid[];

-- Are the owner's authenticators the pinned ones? True while nothing is pinned (today's behaviour).
create or replace function public._owner_factors_ok() returns boolean
language plpgsql stable security definer set search_path = public, auth as $$
declare v_pins uuid[];
begin
  select pinned_factor_ids into v_pins from public.admins where user_id = auth.uid();
  if not found then return false; end if;
  if v_pins is null then return true; end if;
  return exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status::text = 'verified' and f.id = any(v_pins))
     and not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status::text = 'verified' and not (f.id = any(v_pins)));
end $$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid())
     and public._owner_factors_ok()
     and (coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' or public._device_trusted());
$$;

-- Same as trusted_device.sql, plus the pinned-authenticator check.
create or replace function public.admin_trust_device(p_label text default '') returns text
language plpgsql security definer set search_path = public as $$
declare v_tok text;
begin
  if coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
     or not exists (select 1 from public.admins where user_id = auth.uid())
     or not public._owner_factors_ok() then
    raise exception 'admin_only';
  end if;
  update public.trusted_devices set revoked_at = now()
   where id in (select id from public.trusted_devices where user_id = auth.uid() and revoked_at is null and expires_at > now()
                order by created_at desc offset 2);
  v_tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.trusted_devices(user_id, token_hash, label)
    values (auth.uid(), sha256(convert_to(v_tok, 'utf8')), left(coalesce(p_label, ''), 80));
  perform public._audit('device_trusted', 'trusted_device', null, jsonb_build_object('label', left(coalesce(p_label, ''), 80)));
  return v_tok;
end $$;

-- ── attempt records (shared by recovery codes and file 03's alerts) ──
create table if not exists public.security_attempts (
  id bigserial primary key,
  bucket text not null check (char_length(bucket) between 1 and 40),
  subject uuid,
  ok boolean not null,
  at timestamptz not null default now()
);
create index if not exists security_attempts_recent on public.security_attempts (bucket, subject, at desc);
alter table public.security_attempts enable row level security;
revoke all on public.security_attempts from public, anon, authenticated, service_role;
revoke all on sequence public.security_attempts_id_seq from public, anon, authenticated, service_role;

-- ── recovery codes ──
create table if not exists public.owner_recovery_codes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.admins(user_id) on delete cascade,
  code_hash bytea not null unique,
  created_at timestamptz not null default now(),
  used_at timestamptz
);
alter table public.owner_recovery_codes enable row level security;
revoke all on public.owner_recovery_codes from public, anon, authenticated, service_role;

create or replace function public._recovery_hash(p_code text) returns bytea
language sql immutable set search_path = public as $$
  select sha256(convert_to('wcia-recovery:' || upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Fa-f]', '', 'g')), 'utf8'));
$$;

-- New set of 10 codes (old unused ones stop working). Shown once; only hashes are kept.
create or replace function public.admin_new_recovery_codes() returns text[]
language plpgsql security definer set search_path = public as $$
declare v_codes text[] := '{}'; v_raw text; i int;
begin
  if coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
     or not exists (select 1 from public.admins where user_id = auth.uid())
     or not public._owner_factors_ok() then
    raise exception 'admin_only'; -- a trusted device or a recovery code can never make new codes
  end if;
  delete from public.owner_recovery_codes where user_id = auth.uid() and used_at is null;
  for i in 1..10 loop
    v_raw := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12) || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
    insert into public.owner_recovery_codes(user_id, code_hash) values (auth.uid(), public._recovery_hash(v_raw));
    v_codes := v_codes || (substr(v_raw, 1, 4) || '-' || substr(v_raw, 5, 4) || '-' || substr(v_raw, 9, 4) || '-' ||
                           substr(v_raw, 13, 4) || '-' || substr(v_raw, 17, 4) || '-' || substr(v_raw, 21, 4));
  end loop;
  perform public._audit('recovery_codes_made', 'owner_recovery_codes', null, jsonb_build_object('count', 10));
  return v_codes;
end $$;

-- How many unused codes are left (owner only)?
create or replace function public.admin_recovery_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  return jsonb_build_object('unused', (select count(*) from public.owner_recovery_codes where user_id = auth.uid() and used_at is null),
                            'pinned', (select pinned_factor_ids is not null from public.admins where user_id = auth.uid()));
end $$;

-- Use one code after a password sign-in (aal1). Returns { ok, device_token } or { ok:false, reason }.
-- reason: not_owner | locked | invalid. Wrong tries are kept, 5 in an hour lock the codes for that hour.
create or replace function public.owner_use_recovery_code(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_id uuid; v_tok text;
begin
  if v_uid is null or not exists (select 1 from public.admins where user_id = v_uid) or not public._owner_factors_ok() then
    return jsonb_build_object('ok', false, 'reason', 'not_owner');
  end if;
  perform pg_advisory_xact_lock(hashtext('wcia_recovery:' || v_uid::text));
  if (select count(*) from public.security_attempts where bucket = 'recovery_code' and subject = v_uid and not ok
        and at > now() - interval '1 hour') >= 5 then
    return jsonb_build_object('ok', false, 'reason', 'locked');
  end if;
  select id into v_id from public.owner_recovery_codes
   where user_id = v_uid and used_at is null and code_hash = public._recovery_hash(p_code) for update;
  if v_id is null then
    insert into public.security_attempts(bucket, subject, ok) values ('recovery_code', v_uid, false);
    perform public._audit('recovery_code_wrong', 'owner_recovery_codes', null, '{}');
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  update public.owner_recovery_codes set used_at = now() where id = v_id;
  insert into public.security_attempts(bucket, subject, ok) values ('recovery_code', v_uid, true);
  v_tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.trusted_devices(user_id, token_hash, label, expires_at)
    values (v_uid, sha256(convert_to(v_tok, 'utf8')), 'recovery code', now() + interval '24 hours');
  perform public._audit('recovery_code_used', 'owner_recovery_codes', v_id::text, '{}');
  return jsonb_build_object('ok', true, 'device_token', v_tok);
end $$;

-- RDCM runs this ONCE in the Supabase SQL editor (not from the app), right after he scans and verifies his
-- authenticator in the owner panel:   select public.ops_pin_owner_factors();
-- It pins every verified authenticator the owner account has at that moment. Run it again after changing phones.
-- To unpin (back to today's behaviour):   update public.admins set pinned_factor_ids = null;
create or replace function public.ops_pin_owner_factors() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v_uid uuid; v_pins uuid[];
begin
  select user_id into v_uid from public.admins limit 1;
  if v_uid is null then raise exception 'no_owner'; end if;
  select array_agg(f.id order by f.created_at) into v_pins from auth.mfa_factors f
   where f.user_id = v_uid and f.status::text = 'verified' and f.factor_type::text = 'totp';
  if v_pins is null then raise exception 'no_verified_authenticator: verify your authenticator in the owner panel first'; end if;
  update public.admins set pinned_factor_ids = v_pins where user_id = v_uid;
  insert into public.audit_log(actor, action, entity, entity_id, details)
    values (null, 'owner_factors_pinned', 'admins', v_uid::text, jsonb_build_object('count', array_length(v_pins, 1)));
  return jsonb_build_object('pinned', array_length(v_pins, 1));
end $$;

revoke all on function public._owner_factors_ok(), public._recovery_hash(text), public.admin_new_recovery_codes(),
  public.admin_recovery_status(), public.owner_use_recovery_code(text), public.ops_pin_owner_factors() from public, anon, authenticated, service_role;
grant execute on function public.admin_new_recovery_codes(), public.admin_recovery_status(), public.owner_use_recovery_code(text) to authenticated;
-- ops_pin_owner_factors: SQL editor only (postgres). No app role can run it.
