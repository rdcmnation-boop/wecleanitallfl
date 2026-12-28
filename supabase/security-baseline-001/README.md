# Security Baseline 001 — database files (NOT applied)

None of these files has been run on the live Supabase project `we-clean-it-all`. Each one needs RDCM's yes first.
Apply in the Supabase SQL editor, in this order, one file at a time. All are tested on a throwaway Postgres
(`test/run.sh`, run by CI in `.github/workflows/tests.yml`).

| File | What it changes on the live database | Undo |
|---|---|---|
| `01_audit_log_append_only.sql` | `audit_log` gets a hash chain (2 new columns, existing 47 rows hashed once). Editing, deleting or emptying the log is refused for every app role and function. New owner check `admin_audit_verify()`. | `99_undo_01_to_05.sql`, section 01 |
| `02_owner_two_step.sql` | `admins` gets `pinned_factor_ids`. `is_admin()` and `admin_trust_device()` also require that every verified authenticator is a pinned one (no change until RDCM pins). New owner recovery codes (10, hashed, one-time) and an attempt record with a 5-wrong-tries-an-hour lock. | section 02 |
| `03_owner_signin_alerts.sql` | New 5-minute database job `owner-security-watch`: owner sign-in from a new device, an authenticator RDCM did not pin, wrong recovery codes. Alerts go to the owner's bell and to `admin_security_alerts()`. | section 03 |
| `04_ai_caps_per_user.sql` | New `ai_user_allow()` (service role only): 20 AI answers an hour / 60 a day per customer or cleaner, 5 / 10 per guest. Needs the changed `brain` function deployed too (`marketplace/supabase/functions/brain/index.ts`). Daily clean-up job for old attempt records. | section 04 |
| `05_data_deletion.sql` | New functions only: `delete_my_account()`, `admin_delete_user(id)`, SQL-editor `ops_delete_user_data(id)` and `ops_delete_lead_by_phone(phone)`. Deletes nothing by itself. | section 05 |
| `06_remove_old_copy_schema.sql` | Deletes the old in-database copy `backup_20261102` (30 accounts' 2026-11 data). **Cannot be undone.** Only after a real off-site backup has run and been restore-tested. | none |

After applying 02, RDCM pins his authenticator once (after scanning and verifying it in the owner panel):

```sql
select public.ops_pin_owner_factors();
```

Important: re-running `marketplace/supabase/trusted_device.sql` after 02 puts back the old `is_admin()` without the pin
check. If that file is ever re-run, run 02 again right after it.

Run the tests locally: `PGHOST=… PGPORT=… supabase/security-baseline-001/test/run.sh`
