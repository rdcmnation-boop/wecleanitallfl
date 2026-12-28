-- Security Baseline 001, file 04: AI cap per person, on top of the $10 monthly cap and the 300-an-hour site cap.
-- NOT APPLIED. Applying it (and deploying the changed brain function) needs RDCM's yes.
-- Additive and re-runnable. Needs: file 02 (security_attempts).
--
-- What it changes: the brain function asks ai_user_allow() before each AI answer for a customer or cleaner.
--   * signed-in customer or cleaner: at most 20 AI answers an hour and 60 a day,
--   * guest (anonymous account): at most 5 an hour and 10 a day,
--   * owner questions are not limited here (the monthly $ cap still applies).
-- Over the limit the app shows its free built-in replies (mode "limit"), exactly as when the site cap is hit.
-- If this check cannot run, the brain function now refuses the AI call (fails closed) instead of answering.
-- Only the service role (the brain function) can call it; it stores the person's id and time, nothing they typed.

create or replace function public.ai_user_allow(p_uid uuid) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v_guest boolean; v_hour int; v_day int; v_max_hour int; v_max_day int;
begin
  if p_uid is null then return jsonb_build_object('ok', false, 'reason', 'no_user'); end if;
  if exists (select 1 from public.admins where user_id = p_uid) then return jsonb_build_object('ok', true, 'reason', 'owner'); end if;
  select coalesce(u.is_anonymous, false) into v_guest from auth.users u where u.id = p_uid;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_user'); end if;
  v_max_hour := case when v_guest then 5 else 20 end;
  v_max_day  := case when v_guest then 10 else 60 end;
  perform pg_advisory_xact_lock(hashtext('wcia_ai_user:' || p_uid::text));
  select count(*) filter (where at > now() - interval '1 hour'), count(*) into v_hour, v_day
    from public.security_attempts where bucket = 'ai_answer' and subject = p_uid and at > now() - interval '1 day';
  if v_hour >= v_max_hour or v_day >= v_max_day then
    return jsonb_build_object('ok', false, 'reason', 'limit');
  end if;
  insert into public.security_attempts(bucket, subject, ok) values ('ai_answer', p_uid, true);
  return jsonb_build_object('ok', true, 'left_today', v_max_day - v_day - 1);
end $$;

-- Old usage records are not needed after two days.
create or replace function public._security_attempts_prune() returns int
language sql security definer set search_path = public as $$
  with d as (delete from public.security_attempts where at < now() - interval '30 days'
               or (bucket = 'ai_answer' and at < now() - interval '2 days') returning 1)
  select count(*)::int from d;
$$;

revoke all on function public.ai_user_allow(uuid), public._security_attempts_prune() from public, anon, authenticated;
grant execute on function public.ai_user_allow(uuid) to service_role;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'security-attempts-prune';
    perform cron.schedule('security-attempts-prune', '17 4 * * *', 'select public._security_attempts_prune()');
  end if;
end $$;
