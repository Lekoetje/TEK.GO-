-- RECONSTRUCTED REFERENCE BASELINE — NOT AN ORIGINAL HISTORICAL MIGRATION.
-- Generated from a read-only catalog inventory of project uqmvyivngvmmdafwiyuy on 2026-12-26.
-- DO NOT APPLY TO THE LIVE SOURCE PROJECT.
-- Reproduces the observed shared-demo schema, including legacy platform-owner objects.
-- NOT the final isolated tenant template. Validate on a disposable Supabase project first.
-- Not included: data rows, Auth users/configuration, secret values, Supabase-managed functions,
-- and provider-specific settings not exposed by catalogs.

begin;
create schema if not exists private;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
set search_path to public, extensions;
-- Supabase-managed auth, storage, vault, cron and pg_net schemas/extensions are prerequisites.
create or replace function private.current_firm_id() returns uuid language sql stable set search_path = '' as $$ select null::uuid $$;

create table public."activity_logs" (
  "id" uuid default gen_random_uuid() not null,
  "actor_user_id" uuid not null,
  "actor_email" text not null,
  "action" text not null,
  "details" text default ''::text not null,
  "created_at" timestamp with time zone default now() not null,
  "firm_id" uuid default private.current_firm_id() not null
);

create table public."calendar_events" (
  "id" uuid default gen_random_uuid() not null,
  "title" text not null,
  "event_date" date not null,
  "event_type" text default 'Other'::text not null,
  "notes" text,
  "case_id" uuid,
  "created_by" uuid not null,
  "reminder_days_before" integer default 1 not null,
  "reminder_email" text,
  "reminder_sent_at" timestamp with time zone,
  "created_at" timestamp with time zone default now() not null,
  "archived_at" timestamp with time zone,
  "firm_id" uuid default private.current_firm_id() not null
);

create table public."calendar_reminders" (
  "id" uuid default gen_random_uuid() not null,
  "event_id" uuid not null,
  "recipient_user_id" uuid not null,
  "recipient_email" text not null,
  "reminder_type" text not null,
  "scheduled_at" timestamp with time zone not null,
  "sent_at" timestamp with time zone,
  "attempts" integer default 0 not null,
  "last_error" text,
  "created_at" timestamp with time zone default now() not null,
  "status" text default 'pending'::text not null,
  "claimed_at" timestamp with time zone,
  "firm_id" uuid default private.current_firm_id() not null
);

create table public."case_documents" (
  "id" uuid default gen_random_uuid() not null,
  "case_id" uuid not null,
  "file_name" text not null,
  "display_name" text not null,
  "category" text default 'Original document'::text not null,
  "document_date" date,
  "notes" text,
  "storage_path" text not null,
  "mime_type" text not null,
  "file_size" bigint not null,
  "uploaded_by" uuid not null,
  "created_at" timestamp with time zone default now() not null,
  "firm_id" uuid default private.current_firm_id() not null
);

create table public."case_folders" (
  "id" uuid default gen_random_uuid() not null,
  "firm_id" uuid not null,
  "name" text not null,
  "sort_order" integer default 0 not null,
  "created_by" uuid,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);

create table public."firm_accounts" (
  "id" uuid default gen_random_uuid() not null,
  "name" text not null,
  "slug" text not null,
  "join_code" text default encode(gen_random_bytes(12), 'hex'::text) not null,
  "status" text default 'active'::text not null,
  "created_at" timestamp with time zone default now() not null
);

create table public."firm_backup_runs" (
  "id" uuid default gen_random_uuid() not null,
  "firm_id" uuid not null,
  "started_by" uuid,
  "status" text default 'started'::text not null,
  "dropbox_path" text,
  "files_backed_up" integer default 0 not null,
  "records_backed_up" integer default 0 not null,
  "error_message" text,
  "started_at" timestamp with time zone default now() not null,
  "completed_at" timestamp with time zone
);

create table public."firm_dropbox_connections" (
  "firm_id" uuid not null,
  "dropbox_account_id" text,
  "dropbox_account_name" text,
  "encrypted_refresh_token" text not null,
  "connected_by" uuid,
  "connected_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null
);

create table public."firm_dropbox_oauth_states" (
  "state_hash" text not null,
  "firm_id" uuid not null,
  "user_id" uuid not null,
  "created_at" timestamp with time zone default now() not null,
  "expires_at" timestamp with time zone not null
);

create table public."firm_members" (
  "user_id" uuid not null,
  "role" text not null,
  "active" boolean default true not null,
  "created_at" timestamp with time zone default now() not null,
  "firm_id" uuid not null
);

create table public."matter_cases" (
  "id" uuid default gen_random_uuid() not null,
  "case_number" text not null,
  "title" text not null,
  "client" text,
  "opponent" text,
  "court" text,
  "case_type" text default 'Civil'::text not null,
  "opened_on" date,
  "status" text default 'Active'::text not null,
  "assigned_lawyer" text,
  "folder_label" text,
  "notes" text,
  "created_by" uuid not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  "firm_id" uuid default private.current_firm_id() not null,
  "folder_id" uuid
);

create table public."platform_owners" (
  "user_id" uuid not null,
  "created_at" timestamp with time zone default now() not null
);
alter table public."activity_logs" add constraint "activity_logs_pkey" PRIMARY KEY (id);
alter table public."calendar_events" add constraint "calendar_events_pkey" PRIMARY KEY (id);
alter table public."calendar_reminders" add constraint "calendar_reminders_pkey" PRIMARY KEY (id);
alter table public."case_documents" add constraint "case_documents_pkey" PRIMARY KEY (id);
alter table public."case_folders" add constraint "case_folders_pkey" PRIMARY KEY (id);
alter table public."firm_accounts" add constraint "firm_accounts_pkey" PRIMARY KEY (id);
alter table public."firm_backup_runs" add constraint "firm_backup_runs_pkey" PRIMARY KEY (id);
alter table public."firm_dropbox_connections" add constraint "firm_dropbox_connections_pkey" PRIMARY KEY (firm_id);
alter table public."firm_dropbox_oauth_states" add constraint "firm_dropbox_oauth_states_pkey" PRIMARY KEY (state_hash);
alter table public."firm_members" add constraint "firm_members_pkey" PRIMARY KEY (user_id);
alter table public."matter_cases" add constraint "matter_cases_pkey" PRIMARY KEY (id);
alter table public."platform_owners" add constraint "platform_owners_pkey" PRIMARY KEY (user_id);
alter table public."calendar_reminders" add constraint "calendar_reminders_event_id_reminder_type_key" UNIQUE (event_id, reminder_type);
alter table public."case_documents" add constraint "case_documents_storage_path_key" UNIQUE (storage_path);
alter table public."case_folders" add constraint "case_folders_firm_id_id_unique" UNIQUE (firm_id, id);
alter table public."firm_accounts" add constraint "firm_accounts_join_code_key" UNIQUE (join_code);
alter table public."firm_accounts" add constraint "firm_accounts_slug_key" UNIQUE (slug);
alter table public."activity_logs" add constraint "activity_logs_action_check" CHECK (char_length(action) >= 1 AND char_length(action) <= 100);
alter table public."activity_logs" add constraint "activity_logs_details_check" CHECK (char_length(details) <= 2000);
alter table public."calendar_events" add constraint "calendar_events_reminder_days_before_check" CHECK (reminder_days_before >= 0 AND reminder_days_before <= 30);
alter table public."calendar_reminders" add constraint "calendar_reminders_reminder_type_check" CHECK (reminder_type = ANY (ARRAY['day_before'::text, 'event_day'::text]));
alter table public."calendar_reminders" add constraint "calendar_reminders_status_check" CHECK (status = ANY (ARRAY['pending'::text, 'sending'::text, 'sent'::text, 'failed'::text]));
alter table public."case_documents" add constraint "case_documents_file_size_check" CHECK (file_size > 0);
alter table public."case_folders" add constraint "case_folders_name_check" CHECK (length(TRIM(BOTH FROM name)) >= 1 AND length(TRIM(BOTH FROM name)) <= 80);
alter table public."firm_accounts" add constraint "firm_accounts_status_check" CHECK (status = ANY (ARRAY['active'::text, 'suspended'::text]));
alter table public."firm_backup_runs" add constraint "firm_backup_runs_status_check" CHECK (status = ANY (ARRAY['started'::text, 'completed'::text, 'failed'::text]));
alter table public."firm_members" add constraint "firm_members_role_check" CHECK (role = ANY (ARRAY['admin'::text, 'lawyer'::text, 'clerk'::text]));
alter table public."activity_logs" add constraint "activity_logs_actor_user_id_fkey" FOREIGN KEY (actor_user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table public."activity_logs" add constraint "activity_logs_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id);
alter table public."calendar_events" add constraint "calendar_events_case_id_fkey" FOREIGN KEY (case_id) REFERENCES matter_cases(id) ON DELETE SET NULL;
alter table public."calendar_events" add constraint "calendar_events_created_by_fkey" FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public."calendar_events" add constraint "calendar_events_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id);
alter table public."calendar_reminders" add constraint "calendar_reminders_event_id_fkey" FOREIGN KEY (event_id) REFERENCES calendar_events(id) ON DELETE CASCADE;
alter table public."calendar_reminders" add constraint "calendar_reminders_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id);
alter table public."calendar_reminders" add constraint "calendar_reminders_recipient_user_id_fkey" FOREIGN KEY (recipient_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public."case_documents" add constraint "case_documents_case_id_fkey" FOREIGN KEY (case_id) REFERENCES matter_cases(id) ON DELETE CASCADE;
alter table public."case_documents" add constraint "case_documents_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id);
alter table public."case_documents" add constraint "case_documents_uploaded_by_fkey" FOREIGN KEY (uploaded_by) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table public."case_folders" add constraint "case_folders_created_by_fkey" FOREIGN KEY (created_by) REFERENCES auth.users(id);
alter table public."case_folders" add constraint "case_folders_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id) ON DELETE CASCADE;
alter table public."firm_backup_runs" add constraint "firm_backup_runs_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id) ON DELETE CASCADE;
alter table public."firm_backup_runs" add constraint "firm_backup_runs_started_by_fkey" FOREIGN KEY (started_by) REFERENCES auth.users(id) ON DELETE SET NULL;
alter table public."firm_dropbox_connections" add constraint "firm_dropbox_connections_connected_by_fkey" FOREIGN KEY (connected_by) REFERENCES auth.users(id) ON DELETE SET NULL;
alter table public."firm_dropbox_connections" add constraint "firm_dropbox_connections_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id) ON DELETE CASCADE;
alter table public."firm_dropbox_oauth_states" add constraint "firm_dropbox_oauth_states_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id) ON DELETE CASCADE;
alter table public."firm_dropbox_oauth_states" add constraint "firm_dropbox_oauth_states_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public."firm_members" add constraint "firm_members_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id) ON DELETE CASCADE;
alter table public."firm_members" add constraint "firm_members_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public."matter_cases" add constraint "matter_cases_created_by_fkey" FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table public."matter_cases" add constraint "matter_cases_firm_id_fkey" FOREIGN KEY (firm_id) REFERENCES firm_accounts(id);
alter table public."matter_cases" add constraint "matter_cases_folder_same_firm_fk" FOREIGN KEY (firm_id, folder_id) REFERENCES case_folders(firm_id, id) ON DELETE SET NULL (folder_id);
alter table public."platform_owners" add constraint "platform_owners_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
CREATE INDEX activity_logs_actor_created_at_idx ON public.activity_logs USING btree (actor_user_id, created_at DESC);
CREATE INDEX activity_logs_created_at_idx ON public.activity_logs USING btree (created_at DESC);
CREATE INDEX activity_logs_firm_id_idx ON public.activity_logs USING btree (firm_id);
CREATE INDEX calendar_events_case_id_idx ON public.calendar_events USING btree (case_id);
CREATE INDEX calendar_events_created_by_idx ON public.calendar_events USING btree (created_by);
CREATE INDEX calendar_events_event_date_idx ON public.calendar_events USING btree (event_date);
CREATE INDEX calendar_events_firm_id_idx ON public.calendar_events USING btree (firm_id);
CREATE INDEX calendar_reminders_due_idx ON public.calendar_reminders USING btree (scheduled_at) WHERE (sent_at IS NULL);
CREATE INDEX calendar_reminders_firm_id_idx ON public.calendar_reminders USING btree (firm_id);
CREATE INDEX calendar_reminders_recipient_user_id_idx ON public.calendar_reminders USING btree (recipient_user_id);
CREATE INDEX case_documents_case_id_created_at_idx ON public.case_documents USING btree (case_id, created_at DESC);
CREATE INDEX case_documents_firm_id_idx ON public.case_documents USING btree (firm_id);
CREATE INDEX case_documents_uploaded_by_idx ON public.case_documents USING btree (uploaded_by);
CREATE UNIQUE INDEX case_folders_firm_name_unique ON public.case_folders USING btree (firm_id, lower(name));
CREATE INDEX case_folders_firm_sort_idx ON public.case_folders USING btree (firm_id, sort_order, lower(name));
CREATE INDEX firm_members_firm_id_idx ON public.firm_members USING btree (firm_id);
CREATE INDEX matter_cases_case_number_idx ON public.matter_cases USING btree (case_number);
CREATE INDEX matter_cases_created_by_idx ON public.matter_cases USING btree (created_by);
CREATE UNIQUE INDEX matter_cases_firm_case_number_key ON public.matter_cases USING btree (firm_id, case_number);
CREATE INDEX matter_cases_firm_folder_idx ON public.matter_cases USING btree (firm_id, folder_id);
CREATE INDEX matter_cases_firm_id_idx ON public.matter_cases USING btree (firm_id);

CREATE OR REPLACE FUNCTION private.current_firm_id()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select fm.firm_id
  from public.firm_members fm
  join public.firm_accounts fa on fa.id=fm.firm_id and fa.status='active'
  where fm.user_id=(select auth.uid())
    and fm.active=true
  limit 1
$function$;


CREATE OR REPLACE FUNCTION private.is_firm_admin(p_firm_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select exists(select 1 from public.firm_members fm where fm.user_id=(select auth.uid()) and fm.firm_id=p_firm_id and fm.role='admin' and fm.active=true) $function$;


CREATE OR REPLACE FUNCTION private.is_platform_owner()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.platform_owners po
    where po.user_id = (select auth.uid())
  );
$function$;


CREATE OR REPLACE FUNCTION private.prevent_last_platform_owner_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform pg_advisory_xact_lock(hashtext('tekgo_platform_owner_guard'));
  if (select count(*) from public.platform_owners) <= 1 then
    raise exception 'The last TEK.Go Platform Owner cannot be removed. Add and verify a backup owner first.';
  end if;
  return old;
end;
$function$;


CREATE OR REPLACE FUNCTION public.handle_firm_signup()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare selected_firm uuid;
begin
 select f.id into selected_firm from public.firm_accounts f where f.join_code=(new.raw_user_meta_data->>'firm_code') and f.status='active';
 if selected_firm is not null then
  insert into public.firm_members(user_id,firm_id,role,active) values(new.id,selected_firm,'clerk',false) on conflict(user_id) do nothing;
 end if;
 return new;
end;
$function$;


CREATE OR REPLACE FUNCTION public.queue_calendar_reminders()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_email text;
begin
  select u.email into v_email
  from auth.users u
  where u.id = new.created_by;

  if v_email is null or length(trim(v_email)) = 0 then
    raise exception 'The event creator must have a registered email address';
  end if;

  insert into public.calendar_reminders
    (event_id, recipient_user_id, recipient_email, reminder_type, scheduled_at, status)
  values
    (new.id, new.created_by, v_email, 'day_before',
     (((new.event_date - 1)::timestamp + time '08:00') at time zone 'Africa/Maseru'),
     'pending')
  on conflict (event_id, reminder_type) do update
    set recipient_user_id = excluded.recipient_user_id,
        recipient_email = excluded.recipient_email,
        scheduled_at = excluded.scheduled_at,
        sent_at = null,
        status = 'pending',
        attempts = 0,
        claimed_at = null,
        last_error = null;

  insert into public.calendar_reminders
    (event_id, recipient_user_id, recipient_email, reminder_type, scheduled_at, status)
  values
    (new.id, new.created_by, v_email, 'event_day',
     ((new.event_date::timestamp + time '08:00') at time zone 'Africa/Maseru'),
     'pending')
  on conflict (event_id, reminder_type) do update
    set recipient_user_id = excluded.recipient_user_id,
        recipient_email = excluded.recipient_email,
        scheduled_at = excluded.scheduled_at,
        sent_at = null,
        status = 'pending',
        attempts = 0,
        claimed_at = null,
        last_error = null;

  return new;
end;
$function$;


CREATE OR REPLACE FUNCTION public.claim_due_calendar_reminders(p_limit integer DEFAULT 100)
 RETURNS SETOF calendar_reminders
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  with due as (
    select r.id
    from public.calendar_reminders r
    where r.sent_at is null
      and r.scheduled_at <= now()
      and r.attempts < 5
      and (
        r.status in ('pending','failed')
        or (r.status = 'sending' and r.claimed_at < now() - interval '10 minutes')
      )
    order by r.scheduled_at
    for update skip locked
    limit greatest(1, least(coalesce(p_limit,100), 250))
  )
  update public.calendar_reminders r
  set status = 'sending',
      attempts = r.attempts + 1,
      claimed_at = now(),
      last_error = null
  from due
  where r.id = due.id
  returning r.*;
end;
$function$;


CREATE OR REPLACE FUNCTION public.verify_tekgo_reminder_cron(p_timestamp text, p_signature text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'extensions'
AS $function$
declare
  v_secret text;
  v_expected text;
  v_epoch bigint;
begin
  if p_timestamp is null or p_signature is null
     or p_timestamp !~ '^[0-9]{10,}$'
     or p_signature !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  v_epoch := p_timestamp::bigint;
  if abs(extract(epoch from clock_timestamp())::bigint - v_epoch) > 300 then
    return false;
  end if;

  select decrypted_secret into v_secret
  from vault.decrypted_secrets
  where name = 'tekgo_reminder_cron_hmac';

  if v_secret is null then
    return false;
  end if;

  v_expected := encode(
    extensions.hmac(
      convert_to(p_timestamp || '.{}', 'UTF8'),
      convert_to(v_secret, 'UTF8'),
      'sha256'
    ),
    'hex'
  );

  return v_expected = lower(p_signature);
exception when others then
  return false;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_get_firm_join_code()
 RETURNS TABLE(firm_name text, join_code text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare selected_firm uuid;
begin
 select fm.firm_id into selected_firm from public.firm_members fm
 where fm.user_id=(select auth.uid()) and fm.role='admin' and fm.active=true;
 if selected_firm is null then raise exception 'Admin access required'; end if;
 return query select f.name,f.join_code from public.firm_accounts f where f.id=selected_firm and f.status='active';
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_list_firm_accounts()
 RETURNS TABLE(user_id uuid, email text, full_name text, email_confirmed_at timestamp with time zone, role text, active boolean, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare selected_firm uuid;
begin
 select fm.firm_id into selected_firm from public.firm_members fm where fm.user_id=(select auth.uid()) and fm.role='admin' and fm.active=true;
 if selected_firm is null then raise exception 'Admin access required'; end if;
 return query select u.id,u.email::text,coalesce(u.raw_user_meta_data->>'full_name',''),u.email_confirmed_at,fm.role,fm.active,u.created_at
 from public.firm_members fm join auth.users u on u.id=fm.user_id where fm.firm_id=selected_firm order by u.created_at desc;
end;
$function$;


CREATE OR REPLACE FUNCTION public.admin_set_firm_member(p_email text, p_role text, p_active boolean)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare selected_firm uuid; target_id uuid; target_confirmed_at timestamptz; existing_role text; existing_active boolean; active_admins integer;
begin
 select fm.firm_id into selected_firm from public.firm_members fm where fm.user_id=(select auth.uid()) and fm.role='admin' and fm.active=true;
 if selected_firm is null then raise exception 'Admin access required'; end if;
 if p_email is null or btrim(p_email)='' then raise exception 'Enter a valid email address'; end if;
 if p_role is null or p_role not in ('admin','lawyer','clerk') then raise exception 'Choose a valid member role'; end if;
 select u.id,u.email_confirmed_at into target_id,target_confirmed_at from auth.users u where lower(u.email)=lower(btrim(p_email)) limit 1;
 if target_id is null then raise exception 'No registered account found for that email.'; end if;
 if not exists(select 1 from public.firm_members fm where fm.user_id=target_id and fm.firm_id=selected_firm) then raise exception 'This account has not registered using this firm access code.'; end if;
 if coalesce(p_active,false) and target_confirmed_at is null then raise exception 'This person must verify their email address before approval.'; end if;
 select fm.role,fm.active into existing_role,existing_active from public.firm_members fm where fm.user_id=target_id and fm.firm_id=selected_firm;
 if target_id=(select auth.uid()) and (p_role<>'admin' or not coalesce(p_active,false)) then raise exception 'You cannot remove your own active administrator access.'; end if;
 if existing_role='admin' and coalesce(existing_active,false) and (p_role<>'admin' or not coalesce(p_active,false)) then
  select count(*) into active_admins from public.firm_members fm where fm.firm_id=selected_firm and fm.role='admin' and fm.active=true;
  if active_admins<=1 then raise exception 'At least one active administrator must remain.'; end if;
 end if;
 update public.firm_members set role=p_role,active=coalesce(p_active,false) where user_id=target_id and firm_id=selected_firm;
 return 'Member access updated.';
end;
$function$;


CREATE OR REPLACE FUNCTION public.owner_create_firm(p_name text)
 RETURNS TABLE(id uuid, name text, slug text, join_code text, status text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare clean_name text; new_slug text; new_id uuid;
begin
  if not private.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  clean_name := btrim(coalesce(p_name,''));
  if char_length(clean_name)<2 or char_length(clean_name)>120 then raise exception 'Firm name must be between 2 and 120 characters'; end if;
  new_slug := trim(both '-' from regexp_replace(lower(clean_name),'[^a-z0-9]+','-','g')) || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,6);
  insert into public.firm_accounts(name,slug,status)
  values(clean_name,new_slug,'active')
  returning firm_accounts.id into new_id;
  return query select f.id,f.name,f.slug,f.join_code,f.status,f.created_at from public.firm_accounts f where f.id=new_id;
end;
$function$;


CREATE OR REPLACE FUNCTION public.owner_list_firms()
 RETURNS TABLE(id uuid, name text, slug text, join_code text, status text, created_at timestamp with time zone, member_count bigint, case_count bigint, document_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  return query
  select f.id,f.name,f.slug,f.join_code,f.status,f.created_at,
    (select count(*) from public.firm_members m where m.firm_id=f.id),
    (select count(*) from public.matter_cases c where c.firm_id=f.id),
    (select count(*) from public.case_documents d where d.firm_id=f.id)
  from public.firm_accounts f
  order by f.created_at desc;
end;
$function$;


CREATE OR REPLACE FUNCTION public.owner_rotate_firm_code(p_firm_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare new_code text;
begin
  if not private.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  new_code := encode(extensions.gen_random_bytes(12),'hex');
  update public.firm_accounts set join_code=new_code where id=p_firm_id;
  if not found then raise exception 'Firm not found'; end if;
  return new_code;
end;
$function$;


CREATE OR REPLACE FUNCTION public.owner_set_firm_status(p_firm_id uuid, p_status text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.is_platform_owner() then raise exception 'Platform owner access required'; end if;
  if p_status not in ('active','suspended') then raise exception 'Invalid firm status'; end if;
  update public.firm_accounts set status=p_status where id=p_firm_id;
  if not found then raise exception 'Firm not found'; end if;
  return 'Firm status updated.';
end;
$function$;


CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$;

alter table public."activity_logs" enable row level security;
alter table public."calendar_events" enable row level security;
alter table public."calendar_reminders" enable row level security;
alter table public."case_documents" enable row level security;
alter table public."case_folders" enable row level security;
alter table public."firm_accounts" enable row level security;
alter table public."firm_backup_runs" enable row level security;
alter table public."firm_dropbox_connections" enable row level security;
alter table public."firm_dropbox_oauth_states" enable row level security;
alter table public."firm_members" enable row level security;
alter table public."matter_cases" enable row level security;
alter table public."platform_owners" enable row level security;
create policy "Firm admins can view activity logs" on "public"."activity_logs" as permissive for SELECT to "authenticated" using (((firm_id = private.current_firm_id()) AND private.is_firm_admin(firm_id)));
create policy "Firm members can record own activity" on "public"."activity_logs" as permissive for INSERT to "authenticated" with check (((firm_id = private.current_firm_id()) AND (actor_user_id = ( SELECT auth.uid() AS uid)) AND (actor_email = (( SELECT auth.jwt() AS jwt) ->> 'email'::text))));
create policy "Firm members can create calendar events" on "public"."calendar_events" as permissive for INSERT to "authenticated" with check (((firm_id = private.current_firm_id()) AND (created_by = ( SELECT auth.uid() AS uid))));
create policy "Firm members can delete calendar events" on "public"."calendar_events" as permissive for DELETE to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can update calendar events" on "public"."calendar_events" as permissive for UPDATE to "authenticated" using ((firm_id = private.current_firm_id())) with check ((firm_id = private.current_firm_id()));
create policy "Firm members can view calendar events" on "public"."calendar_events" as permissive for SELECT to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Users can view own firm reminders" on "public"."calendar_reminders" as permissive for SELECT to "authenticated" using (((firm_id = private.current_firm_id()) AND (recipient_user_id = ( SELECT auth.uid() AS uid))));
create policy "Firm members can add documents" on "public"."case_documents" as permissive for INSERT to "authenticated" with check (((firm_id = private.current_firm_id()) AND (uploaded_by = ( SELECT auth.uid() AS uid))));
create policy "Firm members can delete documents" on "public"."case_documents" as permissive for DELETE to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can view documents" on "public"."case_documents" as permissive for SELECT to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can create case folders" on "public"."case_folders" as permissive for INSERT to "authenticated" with check (((firm_id = private.current_firm_id()) AND (created_by = ( SELECT auth.uid() AS uid))));
create policy "Firm members can delete case folders" on "public"."case_folders" as permissive for DELETE to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can update case folders" on "public"."case_folders" as permissive for UPDATE to "authenticated" using ((firm_id = private.current_firm_id())) with check ((firm_id = private.current_firm_id()));
create policy "Firm members can view case folders" on "public"."case_folders" as permissive for SELECT to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Members can view own firm" on "public"."firm_accounts" as permissive for SELECT to "authenticated" using (((id = private.current_firm_id()) AND (status = 'active'::text)));
create policy "Firm members can view membership" on "public"."firm_members" as permissive for SELECT to "authenticated" using (((firm_id = private.current_firm_id()) AND ((user_id = ( SELECT auth.uid() AS uid)) OR private.is_firm_admin(firm_id))));
create policy "Firm members can create cases" on "public"."matter_cases" as permissive for INSERT to "authenticated" with check (((firm_id = private.current_firm_id()) AND (created_by = ( SELECT auth.uid() AS uid))));
create policy "Firm members can delete cases" on "public"."matter_cases" as permissive for DELETE to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can update cases" on "public"."matter_cases" as permissive for UPDATE to "authenticated" using ((firm_id = private.current_firm_id())) with check ((firm_id = private.current_firm_id()));
create policy "Firm members can view cases" on "public"."matter_cases" as permissive for SELECT to "authenticated" using ((firm_id = private.current_firm_id()));
create policy "Firm members can delete own case files" on "storage"."objects" as permissive for DELETE to "authenticated" using (((bucket_id = 'case-files'::text) AND ((split_part(name, '/'::text, 1) = (private.current_firm_id())::text) OR (EXISTS ( SELECT 1
   FROM case_documents d
  WHERE ((d.storage_path = objects.name) AND (d.firm_id = private.current_firm_id())))))));
create policy "Firm members can read own case files" on "storage"."objects" as permissive for SELECT to "authenticated" using (((bucket_id = 'case-files'::text) AND ((split_part(name, '/'::text, 1) = (private.current_firm_id())::text) OR (EXISTS ( SELECT 1
   FROM case_documents d
  WHERE ((d.storage_path = objects.name) AND (d.firm_id = private.current_firm_id())))))));
create policy "Firm members can upload own case files" on "storage"."objects" as permissive for INSERT to "authenticated" with check (((bucket_id = 'case-files'::text) AND (split_part(name, '/'::text, 1) = (private.current_firm_id())::text)));
CREATE TRIGGER calendar_events_queue_reminders AFTER INSERT OR UPDATE OF title, event_date, event_type, notes, created_by ON calendar_events FOR EACH ROW EXECUTE FUNCTION queue_calendar_reminders();
CREATE TRIGGER protect_last_platform_owner_delete BEFORE DELETE ON platform_owners FOR EACH ROW EXECUTE FUNCTION private.prevent_last_platform_owner_delete();
CREATE TRIGGER on_auth_user_created_firm_membership AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_firm_signup();
revoke all on function private."current_firm_id"() from public, anon, authenticated, service_role;
grant execute on function private."current_firm_id"() to "authenticated";
grant execute on function private."current_firm_id"() to "service_role";
revoke all on function private."is_firm_admin"(uuid) from public, anon, authenticated, service_role;
grant execute on function private."is_firm_admin"(uuid) to "authenticated";
grant execute on function private."is_firm_admin"(uuid) to "service_role";
revoke all on function private."is_platform_owner"() from public, anon, authenticated, service_role;
grant execute on function private."is_platform_owner"() to "authenticated";
revoke all on function private."prevent_last_platform_owner_delete"() from public, anon, authenticated, service_role;
grant execute on function private."prevent_last_platform_owner_delete"() to public;
revoke all on function public."admin_get_firm_join_code"() from public, anon, authenticated, service_role;
grant execute on function public."admin_get_firm_join_code"() to "authenticated";
grant execute on function public."admin_get_firm_join_code"() to "service_role";
revoke all on function public."admin_list_firm_accounts"() from public, anon, authenticated, service_role;
grant execute on function public."admin_list_firm_accounts"() to "authenticated";
grant execute on function public."admin_list_firm_accounts"() to "service_role";
revoke all on function public."admin_set_firm_member"(text, text, boolean) from public, anon, authenticated, service_role;
grant execute on function public."admin_set_firm_member"(text, text, boolean) to "authenticated";
grant execute on function public."admin_set_firm_member"(text, text, boolean) to "service_role";
revoke all on function public."claim_due_calendar_reminders"(integer) from public, anon, authenticated, service_role;
grant execute on function public."claim_due_calendar_reminders"(integer) to "service_role";
revoke all on function public."handle_firm_signup"() from public, anon, authenticated, service_role;
grant execute on function public."handle_firm_signup"() to "service_role";
revoke all on function public."owner_create_firm"(text) from public, anon, authenticated, service_role;
grant execute on function public."owner_create_firm"(text) to "authenticated";
grant execute on function public."owner_create_firm"(text) to "service_role";
revoke all on function public."owner_list_firms"() from public, anon, authenticated, service_role;
grant execute on function public."owner_list_firms"() to "authenticated";
grant execute on function public."owner_list_firms"() to "service_role";
revoke all on function public."owner_rotate_firm_code"(uuid) from public, anon, authenticated, service_role;
grant execute on function public."owner_rotate_firm_code"(uuid) to "authenticated";
grant execute on function public."owner_rotate_firm_code"(uuid) to "service_role";
revoke all on function public."owner_set_firm_status"(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public."owner_set_firm_status"(uuid, text) to "authenticated";
grant execute on function public."owner_set_firm_status"(uuid, text) to "service_role";
revoke all on function public."queue_calendar_reminders"() from public, anon, authenticated, service_role;
grant execute on function public."queue_calendar_reminders"() to "service_role";
revoke all on function public."rls_auto_enable"() from public, anon, authenticated, service_role;
grant execute on function public."rls_auto_enable"() to "service_role";
revoke all on function public."verify_tekgo_reminder_cron"(text, text) from public, anon, authenticated, service_role;
grant execute on function public."verify_tekgo_reminder_cron"(text, text) to "service_role";
grant USAGE on schema "extensions" to "anon";
grant USAGE on schema "extensions" to "authenticated";
grant USAGE on schema "extensions" to "service_role";
grant CREATE on schema "extensions" to "dashboard_user";
grant USAGE on schema "extensions" to "dashboard_user";
grant USAGE on schema "private" to "authenticated";
grant USAGE on schema "private" to "service_role";
grant USAGE on schema "public" to public;
grant CREATE on schema "public" to "pg_database_owner";
grant USAGE on schema "public" to "pg_database_owner";
grant USAGE on schema "public" to "anon";
grant USAGE on schema "public" to "authenticated";
grant USAGE on schema "public" to "service_role";
grant INSERT on table "public"."activity_logs" to "authenticated";
grant SELECT on table "public"."activity_logs" to "authenticated";
grant DELETE on table "public"."activity_logs" to "service_role";
grant INSERT on table "public"."activity_logs" to "service_role";
grant REFERENCES on table "public"."activity_logs" to "service_role";
grant SELECT on table "public"."activity_logs" to "service_role";
grant TRIGGER on table "public"."activity_logs" to "service_role";
grant TRUNCATE on table "public"."activity_logs" to "service_role";
grant UPDATE on table "public"."activity_logs" to "service_role";
grant DELETE on table "public"."calendar_events" to "authenticated";
grant INSERT on table "public"."calendar_events" to "authenticated";
grant SELECT on table "public"."calendar_events" to "authenticated";
grant UPDATE on table "public"."calendar_events" to "authenticated";
grant DELETE on table "public"."calendar_events" to "service_role";
grant INSERT on table "public"."calendar_events" to "service_role";
grant REFERENCES on table "public"."calendar_events" to "service_role";
grant SELECT on table "public"."calendar_events" to "service_role";
grant TRIGGER on table "public"."calendar_events" to "service_role";
grant TRUNCATE on table "public"."calendar_events" to "service_role";
grant UPDATE on table "public"."calendar_events" to "service_role";
grant DELETE on table "public"."calendar_reminders" to "anon";
grant INSERT on table "public"."calendar_reminders" to "anon";
grant REFERENCES on table "public"."calendar_reminders" to "anon";
grant SELECT on table "public"."calendar_reminders" to "anon";
grant TRIGGER on table "public"."calendar_reminders" to "anon";
grant TRUNCATE on table "public"."calendar_reminders" to "anon";
grant UPDATE on table "public"."calendar_reminders" to "anon";
grant DELETE on table "public"."calendar_reminders" to "authenticated";
grant INSERT on table "public"."calendar_reminders" to "authenticated";
grant REFERENCES on table "public"."calendar_reminders" to "authenticated";
grant SELECT on table "public"."calendar_reminders" to "authenticated";
grant TRIGGER on table "public"."calendar_reminders" to "authenticated";
grant TRUNCATE on table "public"."calendar_reminders" to "authenticated";
grant UPDATE on table "public"."calendar_reminders" to "authenticated";
grant DELETE on table "public"."calendar_reminders" to "service_role";
grant INSERT on table "public"."calendar_reminders" to "service_role";
grant REFERENCES on table "public"."calendar_reminders" to "service_role";
grant SELECT on table "public"."calendar_reminders" to "service_role";
grant TRIGGER on table "public"."calendar_reminders" to "service_role";
grant TRUNCATE on table "public"."calendar_reminders" to "service_role";
grant UPDATE on table "public"."calendar_reminders" to "service_role";
grant DELETE on table "public"."case_documents" to "authenticated";
grant INSERT on table "public"."case_documents" to "authenticated";
grant SELECT on table "public"."case_documents" to "authenticated";
grant UPDATE on table "public"."case_documents" to "authenticated";
grant DELETE on table "public"."case_documents" to "service_role";
grant INSERT on table "public"."case_documents" to "service_role";
grant REFERENCES on table "public"."case_documents" to "service_role";
grant SELECT on table "public"."case_documents" to "service_role";
grant TRIGGER on table "public"."case_documents" to "service_role";
grant TRUNCATE on table "public"."case_documents" to "service_role";
grant UPDATE on table "public"."case_documents" to "service_role";
grant DELETE on table "public"."case_folders" to "authenticated";
grant INSERT on table "public"."case_folders" to "authenticated";
grant REFERENCES on table "public"."case_folders" to "authenticated";
grant SELECT on table "public"."case_folders" to "authenticated";
grant TRIGGER on table "public"."case_folders" to "authenticated";
grant TRUNCATE on table "public"."case_folders" to "authenticated";
grant UPDATE on table "public"."case_folders" to "authenticated";
grant DELETE on table "public"."case_folders" to "service_role";
grant INSERT on table "public"."case_folders" to "service_role";
grant REFERENCES on table "public"."case_folders" to "service_role";
grant SELECT on table "public"."case_folders" to "service_role";
grant TRIGGER on table "public"."case_folders" to "service_role";
grant TRUNCATE on table "public"."case_folders" to "service_role";
grant UPDATE on table "public"."case_folders" to "service_role";
grant DELETE on table "public"."firm_accounts" to "anon";
grant INSERT on table "public"."firm_accounts" to "anon";
grant REFERENCES on table "public"."firm_accounts" to "anon";
grant SELECT on table "public"."firm_accounts" to "anon";
grant TRIGGER on table "public"."firm_accounts" to "anon";
grant TRUNCATE on table "public"."firm_accounts" to "anon";
grant UPDATE on table "public"."firm_accounts" to "anon";
grant DELETE on table "public"."firm_accounts" to "authenticated";
grant INSERT on table "public"."firm_accounts" to "authenticated";
grant REFERENCES on table "public"."firm_accounts" to "authenticated";
grant SELECT on table "public"."firm_accounts" to "authenticated";
grant TRIGGER on table "public"."firm_accounts" to "authenticated";
grant TRUNCATE on table "public"."firm_accounts" to "authenticated";
grant UPDATE on table "public"."firm_accounts" to "authenticated";
grant DELETE on table "public"."firm_accounts" to "service_role";
grant INSERT on table "public"."firm_accounts" to "service_role";
grant REFERENCES on table "public"."firm_accounts" to "service_role";
grant SELECT on table "public"."firm_accounts" to "service_role";
grant TRIGGER on table "public"."firm_accounts" to "service_role";
grant TRUNCATE on table "public"."firm_accounts" to "service_role";
grant UPDATE on table "public"."firm_accounts" to "service_role";
grant DELETE on table "public"."firm_backup_runs" to "service_role";
grant INSERT on table "public"."firm_backup_runs" to "service_role";
grant REFERENCES on table "public"."firm_backup_runs" to "service_role";
grant SELECT on table "public"."firm_backup_runs" to "service_role";
grant TRIGGER on table "public"."firm_backup_runs" to "service_role";
grant TRUNCATE on table "public"."firm_backup_runs" to "service_role";
grant UPDATE on table "public"."firm_backup_runs" to "service_role";
grant DELETE on table "public"."firm_dropbox_connections" to "service_role";
grant INSERT on table "public"."firm_dropbox_connections" to "service_role";
grant REFERENCES on table "public"."firm_dropbox_connections" to "service_role";
grant SELECT on table "public"."firm_dropbox_connections" to "service_role";
grant TRIGGER on table "public"."firm_dropbox_connections" to "service_role";
grant TRUNCATE on table "public"."firm_dropbox_connections" to "service_role";
grant UPDATE on table "public"."firm_dropbox_connections" to "service_role";
grant DELETE on table "public"."firm_dropbox_oauth_states" to "service_role";
grant INSERT on table "public"."firm_dropbox_oauth_states" to "service_role";
grant REFERENCES on table "public"."firm_dropbox_oauth_states" to "service_role";
grant SELECT on table "public"."firm_dropbox_oauth_states" to "service_role";
grant TRIGGER on table "public"."firm_dropbox_oauth_states" to "service_role";
grant TRUNCATE on table "public"."firm_dropbox_oauth_states" to "service_role";
grant UPDATE on table "public"."firm_dropbox_oauth_states" to "service_role";
grant SELECT on table "public"."firm_members" to "authenticated";
grant DELETE on table "public"."firm_members" to "service_role";
grant INSERT on table "public"."firm_members" to "service_role";
grant REFERENCES on table "public"."firm_members" to "service_role";
grant SELECT on table "public"."firm_members" to "service_role";
grant TRIGGER on table "public"."firm_members" to "service_role";
grant TRUNCATE on table "public"."firm_members" to "service_role";
grant UPDATE on table "public"."firm_members" to "service_role";
grant DELETE on table "public"."matter_cases" to "authenticated";
grant INSERT on table "public"."matter_cases" to "authenticated";
grant SELECT on table "public"."matter_cases" to "authenticated";
grant UPDATE on table "public"."matter_cases" to "authenticated";
grant DELETE on table "public"."matter_cases" to "service_role";
grant INSERT on table "public"."matter_cases" to "service_role";
grant REFERENCES on table "public"."matter_cases" to "service_role";
grant SELECT on table "public"."matter_cases" to "service_role";
grant TRIGGER on table "public"."matter_cases" to "service_role";
grant TRUNCATE on table "public"."matter_cases" to "service_role";
grant UPDATE on table "public"."matter_cases" to "service_role";
grant DELETE on table "public"."platform_owners" to "service_role";
grant INSERT on table "public"."platform_owners" to "service_role";
grant REFERENCES on table "public"."platform_owners" to "service_role";
grant SELECT on table "public"."platform_owners" to "service_role";
grant TRIGGER on table "public"."platform_owners" to "service_role";
grant TRUNCATE on table "public"."platform_owners" to "service_role";
grant UPDATE on table "public"."platform_owners" to "service_role";
grant DELETE on table "storage"."bucket_lifecycle_states" to "service_role";
grant INSERT on table "storage"."bucket_lifecycle_states" to "service_role";
grant REFERENCES on table "storage"."bucket_lifecycle_states" to "service_role";
grant SELECT on table "storage"."bucket_lifecycle_states" to "service_role";
grant TRIGGER on table "storage"."bucket_lifecycle_states" to "service_role";
grant TRUNCATE on table "storage"."bucket_lifecycle_states" to "service_role";
grant UPDATE on table "storage"."bucket_lifecycle_states" to "service_role";
grant DELETE on table "storage"."buckets" to "anon";
grant INSERT on table "storage"."buckets" to "anon";
grant SELECT on table "storage"."buckets" to "anon";
grant UPDATE on table "storage"."buckets" to "anon";
grant DELETE on table "storage"."buckets" to "authenticated";
grant INSERT on table "storage"."buckets" to "authenticated";
grant SELECT on table "storage"."buckets" to "authenticated";
grant UPDATE on table "storage"."buckets" to "authenticated";
grant DELETE on table "storage"."buckets" to "service_role";
grant INSERT on table "storage"."buckets" to "service_role";
grant REFERENCES on table "storage"."buckets" to "service_role";
grant SELECT on table "storage"."buckets" to "service_role";
grant TRIGGER on table "storage"."buckets" to "service_role";
grant TRUNCATE on table "storage"."buckets" to "service_role";
grant UPDATE on table "storage"."buckets" to "service_role";
grant DELETE on table "storage"."buckets_analytics" to "anon";
grant INSERT on table "storage"."buckets_analytics" to "anon";
grant SELECT on table "storage"."buckets_analytics" to "anon";
grant UPDATE on table "storage"."buckets_analytics" to "anon";
grant DELETE on table "storage"."buckets_analytics" to "authenticated";
grant INSERT on table "storage"."buckets_analytics" to "authenticated";
grant SELECT on table "storage"."buckets_analytics" to "authenticated";
grant UPDATE on table "storage"."buckets_analytics" to "authenticated";
grant DELETE on table "storage"."buckets_analytics" to "service_role";
grant INSERT on table "storage"."buckets_analytics" to "service_role";
grant REFERENCES on table "storage"."buckets_analytics" to "service_role";
grant SELECT on table "storage"."buckets_analytics" to "service_role";
grant TRIGGER on table "storage"."buckets_analytics" to "service_role";
grant TRUNCATE on table "storage"."buckets_analytics" to "service_role";
grant UPDATE on table "storage"."buckets_analytics" to "service_role";
grant SELECT on table "storage"."buckets_vectors" to "anon";
grant SELECT on table "storage"."buckets_vectors" to "authenticated";
grant SELECT on table "storage"."buckets_vectors" to "service_role";
grant DELETE on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant INSERT on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant REFERENCES on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant SELECT on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant TRIGGER on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant TRUNCATE on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant UPDATE on table "storage"."lifecycle_abandoned_artifacts" to "service_role";
grant DELETE on table "storage"."objects" to "anon";
grant INSERT on table "storage"."objects" to "anon";
grant SELECT on table "storage"."objects" to "anon";
grant UPDATE on table "storage"."objects" to "anon";
grant DELETE on table "storage"."objects" to "authenticated";
grant INSERT on table "storage"."objects" to "authenticated";
grant SELECT on table "storage"."objects" to "authenticated";
grant UPDATE on table "storage"."objects" to "authenticated";
grant DELETE on table "storage"."objects" to "service_role";
grant INSERT on table "storage"."objects" to "service_role";
grant REFERENCES on table "storage"."objects" to "service_role";
grant SELECT on table "storage"."objects" to "service_role";
grant TRIGGER on table "storage"."objects" to "service_role";
grant TRUNCATE on table "storage"."objects" to "service_role";
grant UPDATE on table "storage"."objects" to "service_role";
grant SELECT on table "storage"."s3_multipart_uploads" to "anon";
grant SELECT on table "storage"."s3_multipart_uploads" to "authenticated";
grant DELETE on table "storage"."s3_multipart_uploads" to "service_role";
grant INSERT on table "storage"."s3_multipart_uploads" to "service_role";
grant REFERENCES on table "storage"."s3_multipart_uploads" to "service_role";
grant SELECT on table "storage"."s3_multipart_uploads" to "service_role";
grant TRIGGER on table "storage"."s3_multipart_uploads" to "service_role";
grant TRUNCATE on table "storage"."s3_multipart_uploads" to "service_role";
grant UPDATE on table "storage"."s3_multipart_uploads" to "service_role";
grant SELECT on table "storage"."s3_multipart_uploads_parts" to "anon";
grant SELECT on table "storage"."s3_multipart_uploads_parts" to "authenticated";
grant DELETE on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant INSERT on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant REFERENCES on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant SELECT on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant TRIGGER on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant TRUNCATE on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant UPDATE on table "storage"."s3_multipart_uploads_parts" to "service_role";
grant SELECT on table "storage"."vector_indexes" to "anon";
grant SELECT on table "storage"."vector_indexes" to "authenticated";
grant SELECT on table "storage"."vector_indexes" to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "public" grant SELECT on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "public" grant UPDATE on SEQUENCES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "public" grant USAGE on SEQUENCES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant USAGE on SEQUENCES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "public" grant SELECT on SEQUENCES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "public" grant UPDATE on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "public" grant USAGE on SEQUENCES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant USAGE on SEQUENCES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant SELECT on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant UPDATE on SEQUENCES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on SEQUENCES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant USAGE on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant USAGE on SEQUENCES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "public" grant SELECT on SEQUENCES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "public" grant UPDATE on SEQUENCES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant USAGE on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "public" grant USAGE on SEQUENCES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant EXECUTE on FUNCTIONS to "postgres";
alter default privileges for role "postgres" in schema "public" grant EXECUTE on FUNCTIONS to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant EXECUTE on FUNCTIONS to "anon";
alter default privileges for role "postgres" in schema "public" grant EXECUTE on FUNCTIONS to "anon";
alter default privileges for role "postgres" in schema "public" grant EXECUTE on FUNCTIONS to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant EXECUTE on FUNCTIONS to "authenticated";
alter default privileges for role "postgres" in schema "public" grant EXECUTE on FUNCTIONS to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant EXECUTE on FUNCTIONS to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant DELETE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant DELETE on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant INSERT on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant INSERT on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant MAINTAIN on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant MAINTAIN on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant REFERENCES on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant REFERENCES on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant SELECT on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant TRIGGER on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant TRIGGER on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant TRUNCATE on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant TRUNCATE on TABLES to "postgres";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant UPDATE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "public" grant DELETE on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant DELETE on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant INSERT on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant INSERT on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant MAINTAIN on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant MAINTAIN on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant REFERENCES on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant REFERENCES on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant SELECT on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant TRIGGER on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant TRIGGER on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant TRUNCATE on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant TRUNCATE on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant UPDATE on TABLES to "anon";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on TABLES to "anon";
alter default privileges for role "postgres" in schema "public" grant DELETE on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant DELETE on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant INSERT on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant INSERT on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant MAINTAIN on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant MAINTAIN on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant REFERENCES on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant REFERENCES on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant SELECT on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant TRIGGER on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant TRIGGER on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant TRUNCATE on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant TRUNCATE on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "public" grant UPDATE on TABLES to "authenticated";
alter default privileges for role "supabase_admin" in schema "public" grant DELETE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant DELETE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant INSERT on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant INSERT on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant MAINTAIN on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant MAINTAIN on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant REFERENCES on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant REFERENCES on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant SELECT on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant SELECT on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant TRIGGER on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant TRIGGER on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant TRUNCATE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant TRUNCATE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "public" grant UPDATE on TABLES to "service_role";
alter default privileges for role "supabase_admin" in schema "public" grant UPDATE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant SELECT on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant USAGE on SEQUENCES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant SELECT on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "storage" grant USAGE on SEQUENCES to "anon";
alter default privileges for role "postgres" in schema "storage" grant SELECT on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant USAGE on SEQUENCES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant SELECT on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant USAGE on SEQUENCES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant EXECUTE on FUNCTIONS to "postgres";
alter default privileges for role "postgres" in schema "storage" grant EXECUTE on FUNCTIONS to "anon";
alter default privileges for role "postgres" in schema "storage" grant EXECUTE on FUNCTIONS to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant EXECUTE on FUNCTIONS to "service_role";
alter default privileges for role "postgres" in schema "storage" grant DELETE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant INSERT on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant MAINTAIN on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant REFERENCES on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant SELECT on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant TRIGGER on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant TRUNCATE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on TABLES to "postgres";
alter default privileges for role "postgres" in schema "storage" grant DELETE on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant INSERT on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant MAINTAIN on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant REFERENCES on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant SELECT on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant TRIGGER on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant TRUNCATE on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on TABLES to "anon";
alter default privileges for role "postgres" in schema "storage" grant DELETE on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant INSERT on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant MAINTAIN on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant REFERENCES on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant SELECT on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant TRIGGER on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant TRUNCATE on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on TABLES to "authenticated";
alter default privileges for role "postgres" in schema "storage" grant DELETE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant INSERT on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant MAINTAIN on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant REFERENCES on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant SELECT on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant TRIGGER on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant TRUNCATE on TABLES to "service_role";
alter default privileges for role "postgres" in schema "storage" grant UPDATE on TABLES to "service_role";
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types) values ('case-files','case-files',false,52428800,array['application/msword', 'application/pdf', 'application/vnd.ms-excel', 'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'image/jpeg', 'image/png', 'image/tiff']::text[]) on conflict (id) do update set name=excluded.name, public=excluded.public, file_size_limit=excluded.file_size_limit, allowed_mime_types=excluded.allowed_mime_types;
-- Cron job definitions are reproduced as observed; Vault secrets must be provisioned separately.
select cron.unschedule(jobid) from cron.job where jobname='tekgo-calendar-archive-after-7-days';
select cron.schedule('tekgo-calendar-archive-after-7-days','0 1 * * *',$cron$

    update public.calendar_events
    set archived_at = now()
    where archived_at is null
      and event_date < (current_date - 7);
  
$cron$);
select cron.unschedule(jobid) from cron.job where jobname='tekgo-send-calendar-reminders';
select cron.schedule('tekgo-send-calendar-reminders','*/5 * * * *',$cron$

    select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/send-calendar-reminders',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'anon_jwt'),
        'x-tekgo-cron-timestamp', extract(epoch from clock_timestamp())::bigint::text,
        'x-tekgo-cron-signature', encode(
          extensions.hmac(
            convert_to(extract(epoch from clock_timestamp())::bigint::text || '.{}', 'UTF8'),
            convert_to((select decrypted_secret from vault.decrypted_secrets where name = 'tekgo_reminder_cron_hmac'), 'UTF8'),
            'sha256'
          ),
          'hex'
        )
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 10000
    ) as request_id;
  
$cron$);
-- Supabase-managed event triggers are not recreated. The custom ensure_rls event trigger
-- was observed and is documented in the inventory; RLS is explicitly enabled above.
commit;
