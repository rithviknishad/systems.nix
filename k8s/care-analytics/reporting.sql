-- The `reporting` schema: the ONLY thing evidence_ro can read.
--
-- Applied by the care-analytics-sync CronJob (analytics.yaml) inside the
-- care database, in ONE transaction (psql --single-transaction), every 15
-- minutes. The schema is dropped and rebuilt each run, so editing a
-- function here (even its return type) just works, and after
-- `just care-db-reset` / `care-db-restore` (which drop the whole database)
-- it comes back on the next run without anyone remembering to do it.
--
-- Why FUNCTIONS and not views:
--   * A view records a dependency on every column it reads, and Postgres
--     then refuses `ALTER TABLE ... ALTER COLUMN TYPE` / `DROP COLUMN` on
--     those columns. Django migrations do exactly that, so a view here could
--     wedge a CARE upgrade (celery beat runs the migrations). A LANGUAGE sql
--     function with a string body records no such dependency; if a migration
--     renames a column the function errors when called, and CARE is fine.
--   * SECURITY DEFINER lets evidence_ro run them without any table grants.
--     They execute as reporting_owner (pg_read_all_data, nothing else), with
--     a pinned search_path so nobody can shadow a table name.
--   * Typed parameters: callers can pick a date range but can't inject SQL.
--
-- Rules for anything added here — the Evidence site is PUBLIC:
--   * Aggregates only. No names, phone numbers, addresses, identifiers or
--     free text of patients or staff. Facility names are fine.
--   * Every count of people is a count, never a row per person.
--   * Fully qualify tables (public.emr_patient) and honour soft deletes
--     (`NOT deleted`).
--   * Days are bucketed in IST (CARE stores UTC).
--   * NOTE: this instance holds demo data, so small counts are shown as-is.
--     Before real patient data lands here, add small-cell suppression
--     (e.g. NULL out counts below 5) — see docs/.../services/evidence.md.
--
-- check_function_bodies = off: right after a reset the CARE tables don't
-- exist until celery beat has migrated, and the functions must still be
-- creatable then.

SET check_function_bodies = off;
-- The DROP below NOTICEs on a fresh database; keep the Job log to real problems.
SET client_min_messages = warning;

DROP SCHEMA IF EXISTS reporting CASCADE;
CREATE SCHEMA reporting AUTHORIZATION reporting_owner;
REVOKE ALL ON SCHEMA reporting FROM PUBLIC;
GRANT USAGE ON SCHEMA reporting TO evidence_ro;
-- New functions are executable by PUBLIC by default. The REVOKE at the end
-- takes that back (per-schema default privileges can't revoke a global
-- default, so it has to be explicit); it's the same transaction, so there is
-- no window where PUBLIC can call them.

SET ROLE reporting_owner;

-- Headline numbers for the whole instance.
CREATE FUNCTION reporting.summary()
RETURNS TABLE (
  facilities bigint,
  patients bigint,
  patients_deceased bigint,
  encounters bigint,
  encounters_in_progress bigint,
  appointments bigint,
  service_requests bigint,
  beds bigint,
  beds_occupied bigint
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT
    (SELECT count(*) FROM public.facility_facility WHERE NOT deleted),
    (SELECT count(*) FROM public.emr_patient WHERE NOT deleted),
    (SELECT count(*) FROM public.emr_patient WHERE NOT deleted AND deceased_datetime IS NOT NULL),
    (SELECT count(*) FROM public.emr_encounter WHERE NOT deleted AND status <> 'entered_in_error'),
    (SELECT count(*) FROM public.emr_encounter WHERE NOT deleted AND status = 'in_progress'),
    (SELECT count(*) FROM public.emr_tokenbooking WHERE NOT deleted),
    (SELECT count(*) FROM public.emr_servicerequest WHERE NOT deleted AND status <> 'entered_in_error'),
    (SELECT count(*) FROM public.emr_facilitylocation WHERE NOT deleted AND form = 'bd'),
    (SELECT count(*) FROM public.emr_facilitylocation
       WHERE NOT deleted AND form = 'bd' AND current_encounter_id IS NOT NULL)
$$;

-- Living patients by gender, as recorded (care_analytics_sql's gender split
-- maps only male/female/'Other' and drops CARE's other values to NULL).
CREATE FUNCTION reporting.patients_by_gender()
RETURNS TABLE (gender text, patients bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT coalesce(nullif(gender, ''), 'unknown')::text, count(*)
  FROM public.emr_patient
  WHERE NOT deleted AND deceased_datetime IS NULL
  GROUP BY 1
  ORDER BY 2 DESC, 1
$$;

-- Living patients by age band and gender. Age from date_of_birth, else
-- year_of_birth (CARE stores one or the other).
CREATE FUNCTION reporting.patients_by_age_band()
RETURNS TABLE (age_band text, band_order int, gender text, patients bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  WITH ages AS (
    SELECT
      coalesce(nullif(gender, ''), 'unknown')::text AS gender,
      coalesce(
        date_part('year', age(current_date, date_of_birth))::int,
        date_part('year', current_date)::int - year_of_birth
      ) AS age
    FROM public.emr_patient
    WHERE NOT deleted AND deceased_datetime IS NULL
  )
  SELECT
    CASE
      WHEN age IS NULL THEN 'unknown'
      WHEN age < 15 THEN '0-14'
      WHEN age < 30 THEN '15-29'
      WHEN age < 45 THEN '30-44'
      WHEN age < 60 THEN '45-59'
      WHEN age < 75 THEN '60-74'
      ELSE '75+'
    END,
    CASE
      WHEN age IS NULL THEN 99
      ELSE least(age / 15, 5)
    END,
    gender,
    count(*)
  FROM ages
  GROUP BY 1, 2, 3
  ORDER BY 2, 3
$$;

-- New registrations per IST day.
CREATE FUNCTION reporting.registrations_by_day(
  p_from date DEFAULT current_date - 89,
  p_to date DEFAULT current_date
)
RETURNS TABLE (day date, registrations bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT (created_date AT TIME ZONE 'Asia/Kolkata')::date, count(*)
  FROM public.emr_patient
  WHERE NOT deleted
    AND created_date >= (p_from::timestamp AT TIME ZONE 'Asia/Kolkata')
    AND created_date < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
  GROUP BY 1
  ORDER BY 1
$$;

-- Encounters per facility, class and status (entered-in-error excluded).
CREATE FUNCTION reporting.encounters_by_facility()
RETURNS TABLE (facility text, encounter_class text, status text, encounters bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT f.name::text, e.encounter_class::text, e.status::text, count(*)
  FROM public.emr_encounter e
  JOIN public.facility_facility f ON f.id = e.facility_id
  WHERE NOT e.deleted AND e.status <> 'entered_in_error'
  GROUP BY 1, 2, 3
  ORDER BY 1, 4 DESC
$$;

-- Encounters started per IST day and class.
CREATE FUNCTION reporting.encounters_by_day(
  p_from date DEFAULT current_date - 89,
  p_to date DEFAULT current_date
)
RETURNS TABLE (day date, encounter_class text, encounters bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT (created_date AT TIME ZONE 'Asia/Kolkata')::date, encounter_class::text, count(*)
  FROM public.emr_encounter
  WHERE NOT deleted AND status <> 'entered_in_error'
    AND created_date >= (p_from::timestamp AT TIME ZONE 'Asia/Kolkata')
    AND created_date < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
  GROUP BY 1, 2
  ORDER BY 1, 2
$$;

-- Beds per facility and how many hold an encounter right now (a bed is a
-- location with form 'bd'; CARE sets current_encounter_id while occupied).
CREATE FUNCTION reporting.bed_occupancy()
RETURNS TABLE (facility text, beds bigint, occupied bigint, occupancy_pct numeric)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT
    f.name::text,
    count(*),
    count(l.current_encounter_id),
    round(100.0 * count(l.current_encounter_id) / nullif(count(*), 0), 1)
  FROM public.emr_facilitylocation l
  JOIN public.facility_facility f ON f.id = l.facility_id
  WHERE NOT l.deleted AND l.form = 'bd'
  GROUP BY 1
  ORDER BY 1
$$;

-- Appointments (token bookings) per IST day of the slot, and status.
CREATE FUNCTION reporting.appointments_by_day(
  p_from date DEFAULT current_date - 89,
  p_to date DEFAULT current_date + 30
)
RETURNS TABLE (day date, status text, appointments bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT (s.start_datetime AT TIME ZONE 'Asia/Kolkata')::date, b.status::text, count(*)
  FROM public.emr_tokenbooking b
  JOIN public.emr_tokenslot s ON s.id = b.token_slot_id
  WHERE NOT b.deleted
    AND s.start_datetime >= (p_from::timestamp AT TIME ZONE 'Asia/Kolkata')
    AND s.start_datetime < ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
  GROUP BY 1, 2
  ORDER BY 1, 2
$$;

-- Appointments per facility and kind of schedulable resource
-- (practitioner / location / healthcare service) — never per person.
CREATE FUNCTION reporting.appointments_by_facility()
RETURNS TABLE (facility text, resource_type text, status text, appointments bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT f.name::text, r.resource_type::text, b.status::text, count(*)
  FROM public.emr_tokenbooking b
  JOIN public.emr_tokenslot s ON s.id = b.token_slot_id
  JOIN public.emr_schedulableresource r ON r.id = s.resource_id
  JOIN public.facility_facility f ON f.id = r.facility_id
  WHERE NOT b.deleted
  GROUP BY 1, 2, 3
  ORDER BY 1, 4 DESC
$$;

-- Service requests (lab, imaging, procedures, ...) by category and status.
CREATE FUNCTION reporting.service_requests_by_category()
RETURNS TABLE (category text, status text, service_requests bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT coalesce(category, 'unknown')::text, status::text, count(*)
  FROM public.emr_servicerequest
  WHERE NOT deleted AND status <> 'entered_in_error'
  GROUP BY 1, 2
  ORDER BY 3 DESC
$$;

RESET ROLE;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA reporting FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA reporting TO evidence_ro;
