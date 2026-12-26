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
create table vault.decrypted_secrets(id uuid primary key default gen_random_uuid(), name text unique not null, decrypted_secret text);
create schema if not exists net;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create table auth.users (
  id uuid primary key,
  email text,
  email_confirmed_at timestamptz,
  raw_user_meta_data jsonb,
  created_at timestamptz default now(),
  banned_until timestamptz
);
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.role() returns text language sql stable as $$ select nullif(current_setting('request.jwt.claim.role', true), '') $$;
create or replace function vault.create_secret(p_secret text,p_name text,p_description text default null) returns uuid
language plpgsql as $$ declare v_id uuid; begin
  insert into vault.decrypted_secrets(name,decrypted_secret) values(p_name,p_secret)
  on conflict(name) do update set decrypted_secret=excluded.decrypted_secret
  returning id into v_id; return v_id; end $$;
create or replace function vault.update_secret(p_id uuid,p_secret text,p_name text default null,p_description text default null) returns void
language sql as $$ update vault.decrypted_secrets set decrypted_secret=p_secret,name=coalesce(p_name,name) where id=p_id $$;

create or replace function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $$;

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

create table cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text);
create or replace function cron.unschedule(p_jobid bigint) returns boolean language plpgsql as $cronstub$
begin
  delete from cron.job where jobid=p_jobid;
  return found;
end;
$cronstub$;
create or replace function cron.schedule(p_job_name text,p_schedule text,p_command text) returns bigint language plpgsql as $cronstub$
declare v_jobid bigint;
begin
  delete from cron.job where jobname=p_job_name;
  insert into cron.job(jobname,schedule,command) values(p_job_name,p_schedule,p_command)
  returning jobid into v_jobid;
  return v_jobid;
end;
$cronstub$;
create or replace function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) returns bigint language sql as $$ select 1::bigint $$;


set search_path to public, extensions;
