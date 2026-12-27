-- Enable the Supabase-supported scheduling and outbound HTTP extensions before the tenant baseline.
-- Supabase-managed Auth, Storage, and Vault schemas are supplied by the platform.
create extension if not exists pg_cron;
create extension if not exists pg_net with schema net;
