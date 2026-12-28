-- Sarah: quote requests from the website assistant. Additive and re-runnable. OFF until the owner turns her on.
-- Visitors can only submit through sarah_submit (validated, limited). They can never read a request.
-- Only the owner (2-step session or trusted device, via is_admin) can read or change requests; changes are logged without personal data.
create table if not exists public.sarah_switch (
  id int primary key default 1 check (id = 1), is_on boolean not null default false, updated_at timestamptz not null default now());
insert into public.sarah_switch(id) values (1) on conflict (id) do nothing;
create table if not exists public.sarah_requests (
  id uuid primary key default gen_random_uuid(), created_at timestamptz not null default now(),
  business_type text not null, city text not null, size text not null, often text not null, best_time text not null,
  name text not null, phone text not null check (phone ~ '^[0-9]{10}$'), notes text not null default '',
  status text not null default 'new' check (status in ('new', 'contacted', 'won', 'closed')), consent_at timestamptz not null);
create index if not exists sarah_requests_recent on public.sarah_requests (created_at desc);
alter table public.sarah_switch enable row level security;
alter table public.sarah_requests enable row level security;
revoke all on public.sarah_switch, public.sarah_requests from public, anon, authenticated;

create or replace function public.sarah_info() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('on', is_on) from public.sarah_switch where id = 1; $$;

create or replace function public.sarah_submit(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_phone text; k text; v text; total text;
begin
  if not (select is_on from public.sarah_switch where id = 1) then raise exception 'sarah_off'; end if;
  if p is null or jsonb_typeof(p) <> 'object' or length(p::text) > 3000 then raise exception 'invalid_request'; end if;
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if; -- hidden field: only bots fill it in
  if p->'consent' is distinct from 'true'::jsonb then raise exception 'consent_required'; end if;
  foreach k in array array['type', 'city', 'size', 'often', 'when', 'name'] loop
    v := btrim(coalesce(p->>k, ''));
    if length(v) < 2 or length(v) > 120 then raise exception 'invalid_%', k; end if;
  end loop;
  v_phone := regexp_replace(coalesce(p->>'phone', ''), '\D', '', 'g');
  if length(v_phone) = 11 and left(v_phone, 1) = '1' then v_phone := substr(v_phone, 2); end if;
  if v_phone !~ '^[0-9]{10}$' then raise exception 'invalid_phone'; end if;
  if length(coalesce(p->>'notes', '')) > 500 then raise exception 'invalid_notes'; end if;
  total := concat_ws(' | ', p->>'type', p->>'city', p->>'size', p->>'often', p->>'when', p->>'name', p->>'notes');
  if total ~ '(\d[ -]?){13,16}' then raise exception 'card_number'; end if;
  perform pg_advisory_xact_lock(hashtext('sarah_submit')); -- so two requests at once cannot slip past the limits
  if (select count(*) from public.sarah_requests where phone = v_phone and created_at > now() - interval '1 day') >= 3
     or (select count(*) from public.sarah_requests where created_at > now() - interval '1 hour') >= 30 then raise exception 'too_many'; end if;
  insert into public.sarah_requests(business_type, city, size, often, best_time, name, phone, notes, consent_at)
    values (btrim(p->>'type'), btrim(p->>'city'), btrim(p->>'size'), btrim(p->>'often'), btrim(p->>'when'), btrim(p->>'name'), v_phone, btrim(coalesce(p->>'notes', '')), now());
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_sarah() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  return jsonb_build_object('on', (select is_on from public.sarah_switch where id = 1),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) - 'consent_at' order by r.created_at desc) from (select * from public.sarah_requests order by created_at desc limit 100) r), '[]'::jsonb));
end $$;
create or replace function public.admin_sarah_switch(p_on boolean) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  if p_on is null then raise exception 'invalid_value'; end if;
  update public.sarah_switch set is_on = p_on, updated_at = now() where id = 1;
  insert into public.audit_log(actor, action, entity, entity_id, details) values (auth.uid(), 'set_sarah', 'sarah_switch', '1', jsonb_build_object('on', p_on));
  return public.sarah_info();
end $$;
create or replace function public.admin_sarah_status(p_id uuid, p_status text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  if p_status is null or p_status not in ('new', 'contacted', 'won', 'closed') then raise exception 'invalid_status'; end if;
  update public.sarah_requests set status = p_status where id = p_id; if not found then raise exception 'not_found'; end if;
  insert into public.audit_log(actor, action, entity, entity_id, details) values (auth.uid(), 'sarah_status', 'sarah_requests', p_id::text, jsonb_build_object('status', p_status));
end $$;
create or replace function public.admin_sarah_delete(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  delete from public.sarah_requests where id = p_id; if not found then raise exception 'not_found'; end if;
  insert into public.audit_log(actor, action, entity, entity_id, details) values (auth.uid(), 'sarah_delete', 'sarah_requests', p_id::text, '{}');
end $$;
revoke all on function public.sarah_info(), public.sarah_submit(jsonb), public.admin_sarah(), public.admin_sarah_switch(boolean), public.admin_sarah_status(uuid, text), public.admin_sarah_delete(uuid) from public, anon, authenticated;
grant execute on function public.sarah_info(), public.sarah_submit(jsonb) to anon, authenticated;
grant execute on function public.admin_sarah(), public.admin_sarah_switch(boolean), public.admin_sarah_status(uuid, text), public.admin_sarah_delete(uuid) to authenticated;
