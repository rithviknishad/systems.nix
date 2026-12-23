-- Database roles that let the analytics tools read the care database.
-- Applied by the care-analytics-sync CronJob (analytics.yaml) as the care
-- superuser; every statement is idempotent, so it runs every 15 minutes.
--
-- Roles are cluster-wide, NOT per-database: they (and their ALTER ROLE ...
-- SET defaults) survive `just care-db-reset` / `care-db-restore`, which only
-- drop and recreate the care database.
--
-- psql variables (set by the CronJob from the care-analytics Secret, never
-- echoed): metabase_pw, evidence_pw.

-- Re-granting an existing membership NOTICEs on every run; keep the Job log
-- to real problems.
SET client_min_messages = warning;

-- metabase_ro: Metabase (k8s/metabase) — reads EVERYTHING via
-- pg_read_all_data, by the user's choice (2026-12-23). That includes
-- users_user password hashes and plug tables, which is why raw SQL in
-- Metabase is for admins only and why this role must never back a tool that
-- relays arbitrary SQL from anonymous visitors (that's evidence_ro's job).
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

-- reporting_owner: owns the reporting.* functions (reporting.sql). They are
-- SECURITY DEFINER, so they run with THIS role's rights: read-all, nothing
-- more (not the superuser that creates them). Can't log in.
SELECT 'CREATE ROLE reporting_owner NOLOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'reporting_owner') \gexec
ALTER ROLE reporting_owner WITH NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
GRANT pg_read_all_data TO reporting_owner;

-- evidence_ro: Evidence (k8s/evidence). `evidence serve` relays whatever SQL
-- the browser sends (/api/query), and the site is public with no login, so
-- this role gets NO table access at all — only EXECUTE on the aggregate
-- reporting.* functions (granted in reporting.sql). Bounded connections,
-- short queries: anyone on the internet can make it run something. The
-- limit is 20 because `evidence serve` keeps a node-postgres pool of up to 10
-- and a page fires all its queries at once (at 5, tiles on a 10-tile page
-- failed with "too many connections"); x2 covers a rolling update's overlap.
SELECT 'CREATE ROLE evidence_ro LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'evidence_ro') \gexec
ALTER ROLE evidence_ro WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
  CONNECTION LIMIT 20 PASSWORD :'evidence_pw';
ALTER ROLE evidence_ro SET default_transaction_read_only = on;
ALTER ROLE evidence_ro SET statement_timeout = '15s';
ALTER ROLE evidence_ro SET idle_in_transaction_session_timeout = '1min';
-- Belt and braces: if a future grant ever adds a read-all role, strip it.
SELECT 'REVOKE pg_read_all_data FROM evidence_ro'
WHERE pg_has_role('evidence_ro', 'pg_read_all_data', 'MEMBER') \gexec
