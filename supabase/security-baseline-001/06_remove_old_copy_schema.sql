-- Security Baseline 001, file 06: remove the old in-database copy made on 2026-11-02 (schema backup_20261102).
-- NOT APPLIED. THIS ONE CANNOT BE UNDONE. It needs RDCM's separate yes, and only AFTER a real off-site backup
-- (wcia-backup-plan/weekly-db-backup.yml, in a PRIVATE repository) has run and been restore-tested.
--
-- Why: the copy holds 2026-11 snapshots of 30 sign-in accounts (email, phone, profile data) and every app table,
-- with no row security. The app roles cannot reach it today (no schema access for anon, authenticated or service_role),
-- but it sits inside the same database, so it is not a real backup (it dies with the database) and it keeps copies of
-- people's data after they ask to be deleted.
-- What it changes: deletes schema backup_20261102 and everything in it. Nothing in the app reads it.

do $$
begin
  if to_regnamespace('backup_20261102') is null then raise notice 'backup_20261102 is already gone'; return; end if;
  if has_schema_privilege('anon', 'backup_20261102', 'USAGE') or has_schema_privilege('authenticated', 'backup_20261102', 'USAGE') then
    raise notice 'note: app roles had access to backup_20261102';
  end if;
end $$;
drop schema if exists backup_20261102 cascade;
insert into public.audit_log(actor, action, entity, details) values (null, 'old_copy_removed', 'schema', jsonb_build_object('schema', 'backup_20261102'));
