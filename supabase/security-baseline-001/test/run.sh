#!/usr/bin/env bash
# Tests for supabase/security-baseline-001/*.sql on a throwaway local Postgres. Never touches Supabase.
# Usage: PGHOST=... PGPORT=... supabase/security-baseline-001/test/run.sh
set -u
DB=wcia_sb001_test
HERE="$(cd "$(dirname "$0")" && pwd)"; SQL="$HERE/.."; MP="$HERE/../../../marketplace/supabase"
psql -U postgres -qtAc "drop database if exists $DB" >/dev/null
psql -U postgres -qtAc "create database $DB" >/dev/null
load() { psql -U postgres -d $DB -q -v ON_ERROR_STOP=1 -f "$1" >/dev/null 2>"$HERE/.load.err" || { echo "FAILED loading $1"; cat "$HERE/.load.err"; exit 1; }; }
for f in "$MP/test/supabase_stub.sql" "$HERE/auth_stub_extra.sql" "$MP/schema.sql" "$MP/trusted_device.sql" "$MP/sarah.sql"; do load "$f"; done
sq() { psql -U postgres -d $DB -qtA -c "$1" 2>&1; }
# seed some audit rows BEFORE file 01, so the back-fill is tested
sq "select public._audit('seed_one','test','1','{\"a\":1}'); select public._audit('seed_two','test','2','{}');" >/dev/null
for f in 01_audit_log_append_only 02_owner_two_step 03_owner_signin_alerts 04_ai_caps_per_user 05_data_deletion; do load "$SQL/$f.sql"; done
for f in 01_audit_log_append_only 02_owner_two_step 03_owner_signin_alerts 04_ai_caps_per_user 05_data_deletion; do
  psql -U postgres -d $DB -q -v ON_ERROR_STOP=1 -f "$SQL/$f.sql" >/dev/null 2>&1 || { echo "$f NOT RE-RUNNABLE"; exit 1; }
done
rm -f "$HERE/.load.err"

pass=0; fail=0
# as <uuid|anon|service> <aal> <sql> [device-token]
as() {
  local who="$1" aal="$2" q="$3" tok="${4:-}" hdr='{}'
  [ -n "$tok" ] && hdr="{\"x-device-token\":\"$tok\"}"
  case "$who" in
    anon) psql -U postgres -d $DB -qtA -c "begin; set local role anon; $q; commit;" 2>&1 ;;
    service) psql -U postgres -d $DB -qtA -c "begin; set local role service_role; $q; commit;" 2>&1 ;;
    *) psql -U postgres -d $DB -qtA -c "begin; set local role authenticated; set local request.jwt.claim.sub = '$who'; set local request.jwt.claims = '{\"sub\":\"$who\",\"aal\":\"$aal\"}'; set local request.headers = '$hdr'; $q; commit;" 2>&1 ;;
  esac
}
check() { if [[ "$2" =~ $3 ]]; then pass=$((pass+1)); echo "  ok   $1"; else fail=$((fail+1)); echo "  FAIL $1"; echo "       got: $(echo "$2" | head -3 | tr '\n' ' ')"; echo "       want: $3"; fi; }

OW=00000000-0000-0000-0000-0000000000a1; C1=00000000-0000-0000-0000-0000000000c1; C2=00000000-0000-0000-0000-0000000000c2
W1=00000000-0000-0000-0000-0000000000b1; G1=00000000-0000-0000-0000-0000000000d1
sq "insert into auth.users(id,email,raw_user_meta_data) values
  ('$OW','owner@x.test','{\"role\":\"customer\",\"full_name\":\"Owner\"}'),
  ('$C1','c1@x.test','{\"role\":\"customer\",\"full_name\":\"Ana\",\"phone\":\"9545550101\"}'),
  ('$C2','c2@x.test','{\"role\":\"customer\",\"full_name\":\"Bob\"}'),
  ('$W1','w1@x.test','{\"role\":\"worker\",\"full_name\":\"Maria\",\"kind\":\"individual\"}');
  insert into auth.users(id,email,is_anonymous) values ('$G1',null,true);
  insert into public.admins(user_id) values ('$OW');" >/dev/null
F1=00000000-0000-0000-0000-0000000000f1; F2=00000000-0000-0000-0000-0000000000f2

echo "== 01 audit log can only grow"
check "existing rows were chained"            "$(sq "select count(*) from public.audit_log where row_hash is null")" '^0$'
check "owner can verify the chain: ok"        "$(as $OW aal2 "select public.admin_audit_verify()->>'ok'")" '^true$'
check "new entries are chained"               "$(sq "select public._audit('x','t','3','{}'); select (select prev_hash from public.audit_log order by id desc limit 1) = (select row_hash from public.audit_log order by id desc offset 1 limit 1)")" 't$'
check "signed-in user cannot edit the log"    "$(as $C1 aal1 "update public.audit_log set action='x'")" 'permission denied'
check "service role cannot delete the log"    "$(as service aal1 "delete from public.audit_log")" 'permission denied'
check "owner functions (definer) cannot edit" "$(sq "update public.audit_log set action='hacked' where id=1")" 'append_only'
check "owner functions (definer) cannot delete" "$(sq "delete from public.audit_log where id=1")" 'append_only'
check "truncate is refused"                   "$(sq "truncate public.audit_log")" 'append_only'
check "retention switch alone deletes nothing" "$(sq "begin; set local wcia.retention='on'; delete from public.audit_log; commit;")" 'append_only'
check "customer cannot run the chain check"   "$(as $C1 aal1 "select public.admin_audit_verify()")" 'admin_only'
check "visitor cannot run the chain check"    "$(as anon aal1 "select public.admin_audit_verify()")" 'permission denied'
sq "alter table public.audit_log disable trigger audit_log_append_only; update public.audit_log set details='{\"a\":2}' where action='seed_one'; alter table public.audit_log enable trigger audit_log_append_only;" >/dev/null
check "a changed row is caught by the check"  "$(as $OW aal2 "select (public.admin_audit_verify()->>'ok') || ' ' || (public.admin_audit_verify()->>'first_bad_id')")" '^false [0-9]+$'
sq "alter table public.audit_log disable trigger audit_log_append_only; update public.audit_log set details='{\"a\":1}' where action='seed_one'; alter table public.audit_log enable trigger audit_log_append_only;" >/dev/null
check "restored row: chain ok again"          "$(as $OW aal2 "select public.admin_audit_verify()->>'ok'")" '^true$'

echo "== 02 pinned authenticators"
check "nothing pinned: owner with code is owner (as today)" "$(as $OW aal2 "select public.is_admin()")" '^t$'
check "nothing pinned: password alone is not owner"         "$(as $OW aal1 "select public.is_admin()")" '^f$'
check "pinning needs a verified authenticator"  "$(sq "select public.ops_pin_owner_factors()")" 'no_verified_authenticator'
sq "insert into auth.mfa_factors(id,user_id,factor_type,status) values ('$F1','$OW','totp','verified')" >/dev/null
check "RDCM pins his authenticator"             "$(sq "select public.ops_pin_owner_factors()->>'pinned'")" '^1$'
check "app roles cannot pin"                    "$(as $OW aal2 "select public.ops_pin_owner_factors()")" 'permission denied'
check "pinned: owner with code is owner"        "$(as $OW aal2 "select public.is_admin()")" '^t$'
TOK=$(as $OW aal2 "select public.admin_trust_device('phone')" | head -1)
check "pinned: owner can trust a device"        "$TOK" '^[0-9a-f]{64}$'
check "trusted device works"                    "$(as $OW aal1 "select public.is_admin()" "$TOK")" '^t$'
sq "insert into auth.mfa_factors(id,user_id,factor_type,status) values ('$F2','$OW','totp','verified')" >/dev/null
check "someone else's authenticator: code no longer opens owner powers" "$(as $OW aal2 "select public.is_admin()")" '^f$'
check "someone else's authenticator: trusted device closed too"         "$(as $OW aal1 "select public.is_admin()" "$TOK")" '^f$'
check "someone else's authenticator: cannot trust a device"             "$(as $OW aal2 "select public.admin_trust_device('x')")" 'admin_only'
check "someone else's authenticator: cannot make recovery codes"        "$(as $OW aal2 "select public.admin_new_recovery_codes()")" 'admin_only'
sq "delete from auth.mfa_factors where id='$F2'" >/dev/null
check "after removing it: owner again"          "$(as $OW aal2 "select public.is_admin()")" '^t$'
check "an unverified extra authenticator changes nothing" "$(sq "insert into auth.mfa_factors(user_id,factor_type,status) values ('$OW','totp','unverified')" >/dev/null; as $OW aal2 "select public.is_admin()")" '^t$'
check "customers are never owner"               "$(as $C1 aal2 "select public.is_admin()")" '^f$'

echo "== 02 recovery codes"
CODES=$(as $OW aal2 "select array_to_string(public.admin_new_recovery_codes(), ' ')" | head -1)
check "owner with code gets 10 codes"           "$(echo $CODES | wc -w | tr -d ' ')" '^10$'
check "codes look like XXXX-XXXX-XXXX-XXXX-XXXX-XXXX" "$(echo $CODES | cut -d' ' -f1)" '^[0-9A-F]{4}(-[0-9A-F]{4}){5}$'
check "codes are all different"                 "$(echo $CODES | tr ' ' '\n' | sort -u | wc -l | tr -d ' ')" '^10$'
check "only hashes are stored"                  "$(sq "select count(*) from public.owner_recovery_codes where length(code_hash)=32")" '^10$'
check "trusted device cannot make codes"        "$(as $OW aal1 "select public.admin_new_recovery_codes()" "$TOK")" 'admin_only'
check "password alone cannot make codes"        "$(as $OW aal1 "select public.admin_new_recovery_codes()")" 'admin_only'
check "customer cannot make codes"              "$(as $C1 aal2 "select public.admin_new_recovery_codes()")" 'admin_only'
check "app cannot read the codes table"         "$(as $OW aal2 "select count(*) from public.owner_recovery_codes")" 'permission denied'
check "app cannot read attempt records"         "$(as $OW aal2 "select count(*) from public.security_attempts")" 'permission denied'
check "owner sees 10 unused"                    "$(as $OW aal2 "select public.admin_recovery_status()->>'unused'")" '^10$'
CODE1=$(echo $CODES | cut -d' ' -f1); CODE2=$(echo $CODES | cut -d' ' -f2); CODE3=$(echo $CODES | cut -d' ' -f3)
R=$(as $OW aal1 "select public.owner_use_recovery_code('$(echo $CODE1 | tr 'A-F' 'a-f')')" | head -1)
check "password + a code (any case) works"      "$R" '"ok": true'
RTOK=$(echo "$R" | sed -E 's/.*"device_token": "([0-9a-f]+)".*/\1/')
check "that gives a working 24-hour device"     "$(as $OW aal1 "select public.is_admin()" "$RTOK")" '^t$'
check "the same code works only once"           "$(as $OW aal1 "select public.owner_use_recovery_code('$CODE1')")" '"reason": "invalid"'
check "customer cannot use owner codes"         "$(as $C1 aal1 "select public.owner_use_recovery_code('$CODE2')")" '"reason": "not_owner"'
check "visitor cannot use codes"                "$(as anon aal1 "select public.owner_use_recovery_code('$CODE2')")" 'permission denied'
for i in 1 2 3; do as $OW aal1 "select public.owner_use_recovery_code('0000-0000-0000-0000-0000-000$i')" >/dev/null; done
check "wrong tries are kept (not rolled back)"  "$(sq "select count(*) from public.security_attempts where bucket='recovery_code' and not ok")" '^4$'
as $OW aal1 "select public.owner_use_recovery_code('0000-0000-0000-0000-0000-0009')" >/dev/null
check "5 wrong tries lock even a right code"    "$(as $OW aal1 "select public.owner_use_recovery_code('$CODE2')")" '"reason": "locked"'
sq "update public.security_attempts set at = now() - interval '2 hours' where bucket='recovery_code'" >/dev/null
check "after an hour the right code works"      "$(as $OW aal1 "select public.owner_use_recovery_code('$CODE3')")" '"ok": true'
check "each use is in the audit log"            "$(sq "select count(*) from public.audit_log where action='recovery_code_used'")" '^2$'

echo "== 03 sign-in alerts"
sq "insert into auth.sessions(user_id,created_at,user_agent,ip) values ('$OW', now() - interval '1 day', 'iPhone Safari', '73.1.2.10')" >/dev/null
check "first run learns current devices, no alert" "$(sq "select public._owner_security_watch()->>'learning'")" '^true$'
check "no alert after learning"                 "$(sq "select count(*) from public.owner_security_alerts where kind='new_device_signin'")" '^0$'
sq "insert into auth.sessions(user_id,created_at,user_agent,ip) values ('$OW', now(), 'iPhone Safari', '73.1.2.77')" >/dev/null
sq "select public._owner_security_watch()" >/dev/null
check "same phone, same network: no alert"      "$(sq "select count(*) from public.owner_security_alerts where kind='new_device_signin'")" '^0$'
sq "insert into auth.sessions(user_id,created_at,user_agent,ip) values ('$OW', now(), 'Windows Chrome', '41.9.9.9')" >/dev/null
sq "select public._owner_security_watch()" >/dev/null
check "new device: alert"                       "$(sq "select count(*) from public.owner_security_alerts where kind='new_device_signin'")" '^1$'
check "new device: owner's bell"                "$(sq "select count(*) from public.notifications where user_id='$OW' and template='security_alert' and payload->>'kind'='new_device_signin'")" '^1$'
check "alert has no address or browser in it"   "$(sq "select details::text from public.owner_security_alerts where kind='new_device_signin'")" '^\{"at": [^,]+\}$'
sq "insert into auth.sessions(user_id,created_at,user_agent,ip) values ('$C1', now(), 'Other', '8.8.8.8')" >/dev/null
sq "select public._owner_security_watch()" >/dev/null
check "customers' sign-ins are not watched"     "$(sq "select count(*) from public.owner_security_alerts where kind='new_device_signin'")" '^1$'
sq "insert into auth.mfa_factors(id,user_id,factor_type,status) values ('$F2','$OW','totp','verified')" >/dev/null
sq "select public._owner_security_watch(); select public._owner_security_watch();" >/dev/null
check "unpinned authenticator: one alert"       "$(sq "select count(*) from public.owner_security_alerts where kind='unpinned_authenticator'")" '^1$'
sq "delete from auth.mfa_factors where id='$F2'" >/dev/null
for i in 1 2 3; do as $OW aal1 "select public.owner_use_recovery_code('1111-0000-0000-0000-0000-000$i')" >/dev/null; done
sq "select public._owner_security_watch()" >/dev/null
check "3 wrong recovery codes: alert"           "$(sq "select count(*) from public.owner_security_alerts where kind='recovery_code_tries'")" '^1$'
check "owner reads the alerts"                  "$(as $OW aal2 "select jsonb_array_length(public.admin_security_alerts())")" '^[3-9]$'
check "customer cannot read the alerts"         "$(as $C1 aal1 "select public.admin_security_alerts()")" 'admin_only'
check "app cannot read alert tables directly"   "$(as $OW aal2 "select count(*) from public.owner_known_devices")" 'permission denied'
check "app cannot run the watch"                "$(as $OW aal2 "select public._owner_security_watch()")" 'permission denied'

echo "== 04 AI cap per person"
check "app cannot call the cap check"           "$(as $C1 aal1 "select public.ai_user_allow('$C1')")" 'permission denied'
for i in $(seq 1 20); do as service aal1 "select public.ai_user_allow('$C1')" >/dev/null; done
check "customer: 21st answer in an hour refused" "$(as service aal1 "select public.ai_user_allow('$C1')->>'reason'")" '^limit$'
check "other customer not affected"             "$(as service aal1 "select public.ai_user_allow('$C2')->>'ok'")" '^true$'
for i in $(seq 1 5); do as service aal1 "select public.ai_user_allow('$G1')" >/dev/null; done
check "guest: 6th answer in an hour refused"    "$(as service aal1 "select public.ai_user_allow('$G1')->>'reason'")" '^limit$'
sq "update public.security_attempts set at = now() - interval '2 hours' where bucket='ai_answer' and subject='$G1'" >/dev/null
for i in $(seq 1 5); do as service aal1 "select public.ai_user_allow('$G1')" >/dev/null; done
check "guest: 11th answer in a day refused"     "$(as service aal1 "select public.ai_user_allow('$G1')->>'reason'")" '^limit$'
check "owner is not limited here"               "$(as service aal1 "select public.ai_user_allow('$OW')->>'reason'")" '^owner$'
check "unknown person refused"                  "$(as service aal1 "select public.ai_user_allow('00000000-0000-0000-0000-000000000099')->>'reason'")" '^no_user$'
check "brain function checks the cap and fails closed" "$(grep -c 'userAllowed(base, uid)' "$HERE/../../../marketplace/supabase/functions/brain/index.ts")" '^1$'

echo "== 05 data deletion"
B="insert into public.bookings(segment,service,frequency,zip,urgency,address) values ('residential','standard','once','33308','asap','1 Main St')"
as $C1 aal1 "$B" >/dev/null; as $C2 aal1 "$B" >/dev/null
sq "update public.bookings set worker_id='$W1', status='assigned' where customer_id='$C2'" >/dev/null
sq "create schema if not exists backup_20261102; create table if not exists backup_20261102.profiles(id uuid, email text); insert into backup_20261102.profiles values ('$C1','c1@x.test'),('$C2','c2@x.test');" >/dev/null
check "test setup: customer has a booking"    "$(sq "select count(*) from public.bookings where customer_id='$C1'")" '^1$'
check "visitor cannot delete accounts"          "$(as anon aal1 "select public.delete_my_account()")" 'permission denied'
check "cleaner with a job assigned is refused"  "$(as $W1 aal1 "select public.delete_my_account()")" 'open_jobs'
R=$(as $C1 aal1 "select public.delete_my_account()")
check "customer deletes own account"            "$R" '"deleted": true'
check "their sign-in is gone"                   "$(sq "select count(*) from auth.users where id='$C1'")" '^0$'
check "their profile is gone"                   "$(sq "select count(*) from public.profiles where id='$C1'")" '^0$'
check "their bookings are gone"                 "$(sq "select count(*) from public.bookings where customer_id='$C1'")" '^0$'
check "their row in the old copy is gone"       "$(sq "select count(*) from backup_20261102.profiles where id='$C1'")" '^0$'
check "other people's data stays"               "$(sq "select count(*) from public.profiles where id='$C2'") $(sq "select count(*) from backup_20261102.profiles where id='$C2'")" '^1 1$'
check "the deletion is logged without personal data" "$(sq "select details->>'by' from public.audit_log where action='account_deleted'")" '^self$'
check "customer cannot delete someone else"     "$(as $C2 aal1 "select public.admin_delete_user('$W1')")" 'admin_only'
check "owner without code cannot delete people" "$(as $OW aal1 "select public.admin_delete_user('$G1')")" 'admin_only'
check "owner with code deletes for a person"    "$(as $OW aal2 "select public.admin_delete_user('$G1')")" '"deleted": true'
check "owner account cannot be deleted"         "$(as $OW aal2 "select public.delete_my_account()")" 'owner_account_cannot_be_deleted'
check "app cannot run the SQL-editor version"   "$(as $OW aal2 "select public.ops_delete_user_data('$C2')")" 'permission denied'
sq "update public.sarah_switch set is_on=true" >/dev/null
as anon aal1 "select public.sarah_submit('{\"consent\":true,\"type\":\"Office\",\"city\":\"Sunrise\",\"size\":\"Not sure\",\"often\":\"Weekly\",\"when\":\"Flexible\",\"name\":\"Lead Test\",\"phone\":\"954-555-0199\"}')" >/dev/null
check "a website lead can be deleted by phone"  "$(sq "select public.ops_delete_lead_by_phone('(954) 555-0199')")" '^1$'
check "visitors cannot read website leads"      "$(as anon aal1 "select count(*) from public.sarah_requests")" 'permission denied'
check "customers cannot read website leads"     "$(as $C2 aal1 "select count(*) from public.sarah_requests")" 'permission denied'

echo "== undo works and the files can go back on"
load "$SQL/99_undo_01_to_05.sql"
check "undo: audit log columns removed"         "$(sq "select count(*) from information_schema.columns where table_name='audit_log' and column_name in ('prev_hash','row_hash')")" '^0$'
check "undo: owner with code is owner"          "$(as $OW aal2 "select public.is_admin()")" '^t$'
check "undo: new functions are gone"            "$(sq "select count(*) from pg_proc where proname in ('delete_my_account','ai_user_allow','owner_use_recovery_code','admin_audit_verify','_owner_security_watch')")" '^0$'
for f in 01_audit_log_append_only 02_owner_two_step 03_owner_signin_alerts 04_ai_caps_per_user 05_data_deletion; do load "$SQL/$f.sql"; done
check "re-applied: chain ok"                    "$(as $OW aal2 "select public.admin_audit_verify()->>'ok'")" '^true$'

echo; echo "RESULT: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
