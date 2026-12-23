-- The database role Metabase (k8s/metabase) reads the care database as.
-- Applied by the care-analytics-sync CronJob (analytics.yaml) as the care
-- superuser; every statement is idempotent, so it runs on a schedule.
--
-- Roles are cluster-wide, NOT per-database: metabase_ro (and its ALTER ROLE
-- ... SET defaults) survive `just care-db-reset` / `care-db-restore`, which
-- only drop and recreate the care database.
--
-- psql variable (set by the CronJob from the care-analytics Secret, never
-- echoed): metabase_pw.

-- Re-granting an existing membership NOTICEs on every run; keep the Job log
-- to real problems.
SET client_min_messages = warning;

-- metabase_ro reads EVERYTHING via pg_read_all_data, by the user's choice
-- (2026-12-23) over hand-picked grants, which every reset would wipe. That
-- includes users_user password hashes and plug tables, which is why raw SQL
-- in Metabase is for admins only, and why this role must never back a tool
-- that relays arbitrary SQL from anonymous visitors.
-- Read-only by default and time-boxed: CARE's API mirrors production's tight
-- probe timings, so a runaway report must not hog this Postgres.
SELECT 'CREATE ROLE metabase_ro LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'metabase_ro') \gexec
ALTER ROLE metabase_ro WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
  CONNECTION LIMIT 10 PASSWORD :'metabase_pw';
ALTER ROLE metabase_ro SET default_transaction_read_only = on;
ALTER ROLE metabase_ro SET statement_timeout = '60s';
ALTER ROLE metabase_ro SET idle_in_transaction_session_timeout = '5min';
GRANT pg_read_all_data TO metabase_ro;
