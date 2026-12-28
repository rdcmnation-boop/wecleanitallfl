-- Owner on/off switch for the customer Chat button (Charoncita link). Additive and re-runnable.
-- Anyone may read whether the chat is on. Only the owner (2-step session) can change it, and each change is logged.
create table if not exists public.site_switches (
  id int primary key default 1 check (id = 1),
  chat_on boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.site_switches(id) values (1) on conflict (id) do nothing;
alter table public.site_switches enable row level security;
revoke all on public.site_switches from public, anon, authenticated;

create or replace function public.chat_info()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('on', chat_on) from public.site_switches where id = 1;
$$;
revoke all on function public.chat_info() from public;
grant execute on function public.chat_info() to anon, authenticated;

create or replace function public.admin_set_chat(p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'admin_only'; end if;
  if p_on is null then raise exception 'invalid_value'; end if;
  update public.site_switches set chat_on = p_on, updated_at = now() where id = 1;
  insert into public.audit_log(actor, action, entity, entity_id, details)
    values (auth.uid(), 'set_chat', 'site_switches', '1', jsonb_build_object('on', p_on));
  return public.chat_info();
end $$;
revoke all on function public.admin_set_chat(boolean) from public, anon;
grant execute on function public.admin_set_chat(boolean) to authenticated;
