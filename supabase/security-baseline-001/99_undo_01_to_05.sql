-- Security Baseline 001: undo files 05, 04, 03, 02 and 01 (in that order), back to the database as it was on 2026-12-28.
-- Run only the sections for files that were applied. File 06 cannot be undone.
-- Note: undoing 01 removes the protection of the audit log; undoing 02 deletes recovery codes and attempt records;
-- undoing 03 deletes the security alerts list.

-- ── 05 ──
drop function if exists public.delete_my_account(), public.admin_delete_user(uuid), public.ops_delete_user_data(uuid),
  public.ops_delete_lead_by_phone(text), public._delete_user_data(uuid, text);

-- ── 04 ──
do $$ begin if exists (select 1 from pg_extension where extname = 'pg_cron') then
  perform cron.unschedule(jobid) from cron.job where jobname = 'security-attempts-prune'; end if; end $$;
drop function if exists public.ai_user_allow(uuid), public._security_attempts_prune();

-- ── 03 ──
do $$ begin if exists (select 1 from pg_extension where extname = 'pg_cron') then
  perform cron.unschedule(jobid) from cron.job where jobname = 'owner-security-watch'; end if; end $$;
drop function if exists public.admin_security_alerts(int), public._owner_security_watch(), public._owner_alert(text, text, jsonb),
  public._device_fingerprint(text, inet);
drop table if exists public.owner_security_alerts, public.owner_known_devices, public.owner_security_state;

-- ── 02 ── (is_admin and admin_trust_device go back to the trusted_device.sql versions)
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid())
     and (coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' or public._device_trusted());
$$;
create or replace function public.admin_trust_device(p_label text default '') returns text
language plpgsql security definer set search_path = public as $$
declare v_tok text;
begin
  if coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
     or not exists (select 1 from public.admins where user_id = auth.uid()) then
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
drop function if exists public.admin_new_recovery_codes(), public.admin_recovery_status(), public.owner_use_recovery_code(text),
  public.ops_pin_owner_factors(), public._recovery_hash(text), public._owner_factors_ok();
drop table if exists public.owner_recovery_codes, public.security_attempts;
alter table public.admins drop column if exists pinned_factor_ids;

-- ── 01 ──
drop trigger if exists audit_log_chain on public.audit_log;
drop trigger if exists audit_log_append_only on public.audit_log;
drop trigger if exists audit_log_no_truncate on public.audit_log;
drop function if exists public.admin_audit_verify(), public._audit_chain(), public._audit_append_only(),
  public._audit_row_digest(bytea, bigint, uuid, text, text, text, jsonb, timestamptz);
alter table public.audit_log drop column if exists prev_hash, drop column if exists row_hash;
grant update, delete, truncate on public.audit_log to service_role;
