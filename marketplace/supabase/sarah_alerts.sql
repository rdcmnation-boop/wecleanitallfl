-- Sarah alerts: tells the owner about a new request (bell in the app + free phone notification). Needs sarah.sql, pg_net and the
-- notify_cron_secret already in Vault. The phone notification carries no customer data: it only says there is a new request.
create table if not exists public.push_devices (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique check (length(endpoint) between 20 and 1000), created_at timestamptz not null default now());
alter table public.push_devices enable row level security;
revoke all on public.push_devices from public, anon, authenticated;
grant select, delete on public.push_devices to service_role;

-- Only the real push services of Apple, Google, Mozilla and Microsoft, so the server can never be pointed at another address.
create or replace function public._push_host_ok(p text) returns boolean language sql immutable set search_path = public as $$
  select coalesce(p ~ '^https://([a-z0-9-]+\.push\.apple\.com|fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)/[!-~]+$', false); $$;

create or replace function public._sarah_push(p_kind text) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_kind <> 'setup' and not exists (select 1 from public.push_devices) then return; end if;
  perform net.http_post(url := 'https://fqajygzjteauxornipva.supabase.co/functions/v1/sarah-alert',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'notify_cron_secret')),
    body := jsonb_build_object('kind', p_kind));
end $$;

-- The key that signs alerts. The sarah-alert function makes it once and it stays in Vault: no person ever handles it.
create or replace function public.push_key_get() returns jsonb language sql security definer set search_path = public, vault as $$
  select jsonb_build_object('pub', split_part(decrypted_secret, ' ', 1), 'priv', split_part(decrypted_secret, ' ', 2)) from vault.decrypted_secrets where name = 'sarah_push_key'; $$;
create or replace function public.push_key_init(p_pub text, p_priv text) returns void language plpgsql security definer set search_path = public, vault as $$
begin
  if p_pub is null or p_priv is null or p_pub !~ '^[A-Za-z0-9_-]{87}$' or p_priv !~ '^[A-Za-z0-9_-]{43}$' then raise exception 'invalid_key'; end if;
  perform pg_advisory_xact_lock(hashtext('sarah_push_key'));
  if not exists (select 1 from vault.decrypted_secrets where name = 'sarah_push_key') then
    perform vault.create_secret(p_pub || ' ' || p_priv, 'sarah_push_key', 'Signs owner alerts (sarah-alert)');
  end if;
end $$;
-- The owner's phone needs the public half only.
create or replace function public.admin_push_key() returns text language plpgsql stable security definer set search_path = public, vault as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  return (select split_part(decrypted_secret, ' ', 1) from vault.decrypted_secrets where name = 'sarah_push_key');
end $$;
revoke all on function public.push_key_get(), public.push_key_init(text, text), public.admin_push_key() from public, anon, authenticated;
grant execute on function public.push_key_get(), public.push_key_init(text, text) to service_role;
grant execute on function public.admin_push_key() to authenticated;

-- A failed alert must never lose the customer's request.
create or replace function public._sarah_alert() returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    insert into public.notifications(user_id, channel, template, payload, status) select a.user_id, 'inapp', 'sarah_request', '{}', 'sent' from public.admins a join public.profiles p on p.id = a.user_id;
  exception when others then raise warning 'sarah bell failed: %', sqlerrm; end;
  begin perform public._sarah_push('request'); exception when others then raise warning 'sarah push failed: %', sqlerrm; end;
  return new;
end $$;
create or replace trigger sarah_alert after insert on public.sarah_requests for each row execute function public._sarah_alert();

create or replace function public.admin_push_add(p_endpoint text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  if not public._push_host_ok(p_endpoint) then raise exception 'invalid_device'; end if;
  if (select count(*) from public.push_devices where user_id = auth.uid() and endpoint <> p_endpoint) >= 5 then raise exception 'too_many_devices'; end if;
  insert into public.push_devices(user_id, endpoint) values (auth.uid(), p_endpoint) on conflict (endpoint) do update set user_id = excluded.user_id;
  insert into public.audit_log(actor, action, entity, details) values (auth.uid(), 'push_add', 'push_devices', '{}');
end $$;
create or replace function public.admin_push_remove(p_endpoint text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  delete from public.push_devices where endpoint = p_endpoint and user_id = auth.uid();
  insert into public.audit_log(actor, action, entity, details) values (auth.uid(), 'push_remove', 'push_devices', '{}');
end $$;
create or replace function public.admin_push_test() returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  perform public._sarah_push('test');
end $$;
revoke all on function public._push_host_ok(text), public._sarah_push(text), public._sarah_alert(), public.admin_push_add(text), public.admin_push_remove(text), public.admin_push_test() from public, anon, authenticated;
grant execute on function public.admin_push_add(text), public.admin_push_remove(text), public.admin_push_test() to authenticated;
