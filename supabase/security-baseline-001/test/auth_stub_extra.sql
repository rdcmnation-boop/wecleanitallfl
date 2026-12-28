-- Extra stand-ins for Supabase's auth tables used by Security Baseline 001 (local tests only).
alter table auth.users add column if not exists is_anonymous boolean not null default false;
create table if not exists auth.mfa_factors (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
  factor_type text not null default 'totp', status text not null default 'unverified', created_at timestamptz not null default now());
create table if not exists auth.sessions (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(), user_agent text, ip inet, aal text default 'aal1');
