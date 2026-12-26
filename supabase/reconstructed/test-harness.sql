-- Local PostgreSQL compatibility harness for syntax-checking the reconstructed reference baseline.
-- This is not a substitute for a clean Supabase project test.
do $roles$
begin
  create role anon nologin;
exception when duplicate_object then null;
end
$roles$;
do $roles$
begin
  create role authenticated nologin;
exception when duplicate_object then null;
end
$roles$;
do $roles$
begin
  create role service_role nologin bypassrls;
exception when duplicate_object then null;
end
$roles$;
do $roles$
begin
  create role supabase_admin nologin;
exception when duplicate_object then null;
end
$roles$;
do $roles$
begin
  create role dashboard_user nologin;
exception when duplicate_object then null;
end
$roles$;

create schema if not exists auth;
create schema if not exists storage;
create schema if not exists vault;
create schema if not exists cron;
create schema if not exists net;
create schema if not exists extensions;

create table auth.users (
  id uuid primary key,
  email text,
  email_confirmed_at timestamptz,
  raw_user_meta_data jsonb,
  created_at timestamptz default now(),
  banned_until timestamptz
);
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.jwt() returns jsonb language sql stable as $ select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $;

create table storage.buckets (
  id text primary key,
  name text not null,
  public boolean not null default false,
  file_size_limit bigint,
  allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text,
  name text
);
alter table storage.objects enable row level security;

create table vault.decrypted_secrets (name text primary key, decrypted_secret text);
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create or replace function cron.unschedule(bigint) returns boolean language sql as $$ select true $$;
create or replace function cron.schedule(text,text,text) returns bigint language sql as $$ select 1::bigint $$;
create or replace function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) returns bigint language sql as $$ select 1::bigint $$;

create or replace function extensions.gen_random_bytes(integer) returns bytea
language sql immutable as $$ select decode(repeat('00', $1 * 2), 'hex') $$;
create or replace function extensions.digest(bytea,text) returns bytea
language sql immutable as $$ select decode(md5(encode($1,'hex')) || md5('x' || encode($1,'hex')), 'hex') $$;
create or replace function extensions.hmac(bytea,bytea,text) returns bytea
language sql immutable as $$ select decode(repeat('00', 32), 'hex') $$;

set search_path to public, extensions;
