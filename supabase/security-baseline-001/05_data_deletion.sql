-- Security Baseline 001, file 05: really delete a person's data when they (or RDCM for them) ask.
-- NOT APPLIED. Applying it to the live database needs RDCM's yes. It adds functions only; it deletes nothing by itself.
-- Additive and re-runnable. Needs: schema.sql (+ whatsapp_agent.sql for wa_messages, both live).
--
-- What it adds:
--   * delete_my_account()        a signed-in customer, cleaner or guest deletes their own account and data now.
--   * admin_delete_user(id)      the owner (2-step) deletes a person's account and data for them.
--   * ops_delete_user_data(id)   the same, run by RDCM in the Supabase SQL editor (no app role can run it).
--   * ops_delete_lead_by_phone(phone)  deletes Saralinda website requests from one phone number (SQL editor only).
-- What "delete" removes: the sign-in account (auth.users) and, through the existing ON DELETE CASCADE links, the profile,
-- cleaner profile, their own bookings and the offers and reviews on them, reviews they wrote or received as a cleaner,
-- their alerts, insurance, coverage and compliance rows, owner phone alerts and sessions; their WhatsApp messages
-- (the link there is SET NULL, so they are deleted first); and their rows in the old in-database copy backup_20261102,
-- if it still exists. Bookings they cleaned for someone else stay with that customer, without them (worker set to empty).
-- What it keeps: the audit log (it only holds the account id and the action, and it cannot be edited by design).
-- It refuses while the person has a job assigned or in progress, and it never deletes the owner account.
-- Documents in the private storage bucket must be removed with the Storage API (Supabase blocks SQL deletes there);
-- the result says how many are left (live 2026-12-28: none stored).

create or replace function public._delete_user_data(p_user uuid, p_by text) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v_open int; v_wa int := 0; v_backup int := 0; v_files int := 0; v_n int; t record;
begin
  if p_user is null then raise exception 'invalid_user'; end if;
  if exists (select 1 from public.admins where user_id = p_user) then raise exception 'owner_account_cannot_be_deleted'; end if;
  if not exists (select 1 from auth.users where id = p_user) then raise exception 'not_found'; end if;
  select count(*) into v_open from public.bookings
   where (customer_id = p_user or worker_id = p_user) and status in ('assigned', 'in_progress');
  if v_open > 0 then raise exception 'open_jobs: finish or cancel % job(s) first', v_open; end if;

  if to_regclass('public.wa_messages') is not null then
    delete from public.wa_messages where user_id = p_user; get diagnostics v_wa = row_count;
  end if;
  -- the old in-database copy (see 06): remove this person's rows too
  for t in select c.table_name, c.column_name from information_schema.columns c
            where c.table_schema = 'backup_20261102' and c.data_type = 'uuid'
              and ((c.table_name in ('auth_users', 'profiles', 'workers') and c.column_name = 'id')
                   or c.column_name in ('user_id', 'customer_id')) loop
    execute format('delete from backup_20261102.%I where %I = $1', t.table_name, t.column_name) using p_user;
    get diagnostics v_n = row_count; v_backup := v_backup + v_n;
  end loop;
  if to_regclass('storage.objects') is not null then
    select count(*) into v_files from storage.objects where bucket_id = 'worker-docs' and name like p_user::text || '/%';
  end if;

  delete from auth.users where id = p_user;  -- cascades to profiles, workers, bookings, reviews, notifications, ...
  insert into public.audit_log(actor, action, entity, entity_id, details)
    values (case when p_by = 'self' then null else auth.uid() end, 'account_deleted', 'auth.users', p_user::text,
            jsonb_build_object('by', p_by, 'whatsapp', v_wa, 'old_copy_rows', v_backup, 'files_left', v_files));
  return jsonb_build_object('deleted', true, 'whatsapp_messages', v_wa, 'old_copy_rows', v_backup, 'files_left_in_storage', v_files);
end $$;

create or replace function public.delete_my_account() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  return public._delete_user_data(auth.uid(), 'self');
end $$;

create or replace function public.admin_delete_user(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  return public._delete_user_data(p_user, 'owner');
end $$;

create or replace function public.ops_delete_user_data(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return public._delete_user_data(p_user, 'sql_editor');
end $$;

create or replace function public.ops_delete_lead_by_phone(p_phone text) returns int
language plpgsql security definer set search_path = public as $$
declare v_phone text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'); v_n int;
begin
  if length(v_phone) = 11 and left(v_phone, 1) = '1' then v_phone := substr(v_phone, 2); end if;
  if v_phone !~ '^[0-9]{10}$' then raise exception 'invalid_phone'; end if;
  delete from public.sarah_requests where phone = v_phone; get diagnostics v_n = row_count;
  insert into public.audit_log(actor, action, entity, details) values (null, 'leads_deleted', 'sarah_requests', jsonb_build_object('count', v_n));
  return v_n;
end $$;

revoke all on function public._delete_user_data(uuid, text), public.delete_my_account(), public.admin_delete_user(uuid),
  public.ops_delete_user_data(uuid), public.ops_delete_lead_by_phone(text) from public, anon, authenticated, service_role;
grant execute on function public.delete_my_account(), public.admin_delete_user(uuid) to authenticated;
-- ops_*: SQL editor only (postgres).
