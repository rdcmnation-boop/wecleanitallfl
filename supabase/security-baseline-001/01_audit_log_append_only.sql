-- Security Baseline 001, file 01: the owner audit log can only grow.
-- NOT APPLIED. Applying it to the live database needs RDCM's yes.
-- Additive and re-runnable. Needs: marketplace/supabase/schema.sql (public.audit_log, public.is_admin).
--
-- What it changes:
--   * public.audit_log gets two columns, prev_hash and row_hash. Every new row is chained to the one before it
--     (SHA-256 of the previous row's hash + this row's content), so a removed or edited row shows up as a broken chain.
--   * UPDATE, DELETE and TRUNCATE on public.audit_log are refused for every role the app or its functions use
--     (anon, authenticated, service_role and SECURITY DEFINER functions). Only a superuser who first drops the trigger
--     could change it, and that leaves a broken chain.
--   * One narrow exception, matching agents_retention.sql (owner decision: keep 1 year): rows older than
--     agent_settings.audit_retention_days (at least 30) may be deleted, only while wcia.retention = 'on'.
--     The chain then simply starts at the oldest row that is kept; a gap in the middle shows as broken.
--   * admin_audit_verify(): the owner (2-step) can check the whole chain.
-- Existing rows: hashed once, in id order, when this file runs (the trigger is created after that).

alter table public.audit_log add column if not exists prev_hash bytea;
alter table public.audit_log add column if not exists row_hash bytea;

create or replace function public._audit_row_digest(p_prev bytea, p_id bigint, p_actor uuid, p_action text, p_entity text,
  p_entity_id text, p_details jsonb, p_created timestamptz) returns bytea
language sql immutable set search_path = public as $$
  select sha256(coalesce(p_prev, '\x'::bytea) || convert_to(concat_ws('|', p_id::text, coalesce(p_actor::text, '-'), p_action, p_entity,
    coalesce(p_entity_id, '-'), coalesce(p_details, '{}'::jsonb)::text, to_char(p_created at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')), 'utf8'));
$$;

-- Hash rows that exist before the chain starts (only rows without a hash; safe to re-run).
do $$
declare r record; v_prev bytea;
begin
  if exists (select 1 from pg_trigger where tgname = 'audit_log_append_only' and tgrelid = 'public.audit_log'::regclass) then
    return; -- chain already running
  end if;
  for r in select * from public.audit_log order by id loop
    update public.audit_log set prev_hash = v_prev,
      row_hash = public._audit_row_digest(v_prev, r.id, r.actor, r.action, r.entity, r.entity_id, r.details, r.created_at)
     where id = r.id returning row_hash into v_prev;
  end loop;
end $$;

-- New rows: link to the newest row. The advisory lock keeps two inserts from linking to the same parent.
create or replace function public._audit_chain() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_prev bytea;
begin
  perform pg_advisory_xact_lock(hashtext('wcia_audit_chain'));
  select row_hash into v_prev from public.audit_log order by id desc limit 1;
  new.created_at := coalesce(new.created_at, now());
  new.details := coalesce(new.details, '{}'::jsonb);
  new.prev_hash := v_prev;
  new.row_hash := public._audit_row_digest(v_prev, new.id, new.actor, new.action, new.entity, new.entity_id, new.details, new.created_at);
  return new;
end $$;

create or replace function public._audit_append_only() returns trigger
language plpgsql set search_path = public as $$
declare v_days int;
begin
  if tg_op = 'DELETE' and current_setting('wcia.retention', true) = 'on' then
    begin
      select audit_retention_days into v_days from public.agent_settings where id = 1;
    exception when others then v_days := null; -- retention not set up: nothing may be deleted
    end;
    if v_days is not null and v_days >= 30 and old.created_at < now() - make_interval(days => v_days) then
      return old;
    end if;
  end if;
  raise exception 'append_only: audit_log cannot be changed or deleted';
end $$;

drop trigger if exists audit_log_chain on public.audit_log;
create trigger audit_log_chain before insert on public.audit_log for each row execute function public._audit_chain();
drop trigger if exists audit_log_append_only on public.audit_log;
create trigger audit_log_append_only before update or delete on public.audit_log for each row execute function public._audit_append_only();
drop trigger if exists audit_log_no_truncate on public.audit_log;
create trigger audit_log_no_truncate before truncate on public.audit_log for each statement execute function public._audit_append_only();

-- The app never needs to change the log, so take those rights away too (the trigger is the real guard).
revoke update, delete, truncate on public.audit_log from anon, authenticated, service_role;

-- Owner check of the whole chain: ok = true when every row links to the one before it and its hash matches.
create or replace function public.admin_audit_verify() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r record; v_prev bytea; v_first boolean := true; v_n int := 0; v_bad bigint;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  for r in select * from public.audit_log order by id loop
    if (not v_first and r.prev_hash is distinct from v_prev)
       or r.row_hash is distinct from public._audit_row_digest(r.prev_hash, r.id, r.actor, r.action, r.entity, r.entity_id, r.details, r.created_at) then
      v_bad := r.id; exit;
    end if;
    v_prev := r.row_hash; v_first := false; v_n := v_n + 1;
  end loop;
  return jsonb_build_object('ok', v_bad is null, 'rows_checked', v_n, 'first_bad_id', v_bad);
end $$;

revoke all on function public._audit_row_digest(bytea, bigint, uuid, text, text, text, jsonb, timestamptz), public._audit_chain(),
  public._audit_append_only(), public.admin_audit_verify() from public, anon, authenticated;
grant execute on function public.admin_audit_verify() to authenticated;
