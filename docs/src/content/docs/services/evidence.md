---
title: "Evidence — public CARE reports as code"
description: "Evidence (open source, MIT) at evidence.rithviknishad.dev: Markdown + SQL report pages kept in this repo, served live and public, over a database role that can only call aggregate reporting functions."
sidebar:
  label: "Evidence"
  order: 14
---

[Evidence](https://github.com/evidence-dev/evidence) (open source, MIT) turns
Markdown pages with SQL in them into a report site. Here it serves **CARE
reports**, public and with no login, at `https://evidence.rithviknishad.dev`.
Every page is a file in `k8s/evidence/project/pages/`, so a report change is a
reviewed commit and `just evidence-deploy`.

It is the declarative half of the analytics pair. [Metabase](/services/metabase/)
is for exploring behind a login; Evidence publishes fixed reports to anyone.

```mermaid
flowchart LR
    user[Browser - anyone] -->|https evidence.rithviknishad.dev| cf[Cloudflare edge + tunnel]
    cf --> traefik[Traefik]
    traefik -->|:3000| ev[evidence serve]
    ev -->|evidence_ro: EXECUTE on reporting.* only| fns[reporting.* functions<br/>SECURITY DEFINER, owner reporting_owner]
    fns -->|read-all, aggregates out| care[(care postgres)]
    sync[care-analytics-sync CronJob<br/>every 15 min] -.->|rebuilds schema, sets roles| fns
```

| | |
|---|---|
| URL | `https://evidence.rithviknishad.dev` (public, no login) |
| Image | `evidencedev/serve:0.16.0`, pinned by digest |
| Pages | `k8s/evidence/project/pages/*.md` → ConfigMap `evidence-pages` |
| Config | `k8s/evidence/project/{evidence.config.yaml,connection.yaml}` → ConfigMap `evidence-project` |
| Database | care Postgres as `evidence_ro`: the `reporting` schema only |
| Secret | `secrets/evidence.enc.yaml` → k8s Secret `evidence-secret` (`CARE_DB_PASSWORD`) |
| SQL | `k8s/care-analytics/reporting.sql` (functions), `roles.sql` (roles) |

## Evidence as it is now

Evidence was rebuilt in 2026, and most guides online describe the old version:
a static-site generator (`npm run sources`, `npm run build`) whose last npm
release was in February 2026. The current open-source version is a single CLI,
`evidence`, plus the Docker image `evidencedev/serve`:

- **Live queries.** `evidence serve` runs page SQL against the database each
  time a page loads (a *direct connector*). There's no build step and no data
  snapshot.
- **Markdoc components**: `{% bar_chart data="q" x="day" y="sum(n)" /%}`, with
  ```` ```sql q ```` fences for queries. Reference:
  [docs.evidence.dev](https://docs.evidence.dev).
- **Self-hosting is a subset.** One shared HTTP Basic Auth login or none. No
  user accounts, page-level access control, row-level security or SQL
  models; those are Evidence Studio, the paid cloud.
- **0.x and fast-moving**: 0.12 to 0.16 between November and December 2026.
  The image is pinned, and `project.evidence` in `evidence.config.yaml`
  follows it.

## Why public is safe: the reporting schema

`evidence serve` runs queries server-side through `/api/query`, and that
endpoint takes **whatever SQL the browser sends**. With the login off,
Evidence's own source calls it "an open SQL relay against the warehouse". So
the protection can't live in Evidence. It lives in the database role:

- **`evidence_ro` has no table access at all.** It can `EXECUTE` the
  functions in the `reporting` schema and nothing else. A visitor's
  `select * from public.emr_patient` gets `permission denied`.
- **The functions return aggregates only.** No names, phone numbers,
  addresses, identifiers or free text; every count of people is a count.
  Facility names are fine. They are `SECURITY DEFINER`, owned by
  `reporting_owner` (`pg_read_all_data`, nothing else, can't log in), with a
  pinned `search_path` and typed parameters, so callers can choose a date
  range but can't inject SQL.
- **Budget for strangers**: read-only transactions, `statement_timeout =
  15s`, at most 20 connections (Evidence pools up to 10 per pod). The worst a
  visitor can do is spend those.
- `EVIDENCE_ALLOWED_HOSTS` makes it answer only `evidence.rithviknishad.dev`
  (and IPs, for the kubelet probes). Any other Host header gets 403.

**Never point `connection.yaml` at a broader role while the site is public.**
For private reports, run a second Evidence with `EVIDENCE_BASIC_USER` /
`EVIDENCE_BASIC_PASSWORD`, or use [Metabase](/services/metabase/).

:::caution[Before real patient data]
This CARE instance holds demo data, so small counts are shown as they are.
Before real data lands in it, add small-cell suppression to the reporting
functions (for example, NULL any count below 5). Otherwise a count of 1 for a
rare age band or diagnosis can point to a person. It belongs on the same
checklist as turning off ABDM developer mode ([CARE › ABDM](/services/care/#gotchas)).
:::

### Why functions and not views

A view records a dependency on every column it reads, and Postgres then
refuses `ALTER COLUMN TYPE` or `DROP COLUMN` on those columns. Django
migrations do exactly that, and CARE's celery beat runs them on start, so a
view over CARE's tables could wedge a CARE upgrade. A `LANGUAGE sql` function
with a string body records no such dependency. If a migration renames a column,
the function fails when called and CARE carries on.

### How the schema stays in place

The `care-analytics-sync` CronJob (`k8s/care-analytics/`, in the `care`
namespace, every 15 minutes) runs as the care superuser:

1. `roles.sql`: creates or updates `metabase_ro`, `evidence_ro` and
   `reporting_owner`, with passwords from the `care-analytics` Secret.
2. `reporting.sql`: **drops and rebuilds** the `reporting` schema in one
   transaction (Evidence sees the old functions or the new ones, never an
   empty schema), then grants `EXECUTE` to `evidence_ro` only.

`just care-db-reset` and `care-db-restore` drop the whole care database, so
the schema goes with it. The next run puts it back, or run
`just care-analytics-sync` straight away. Roles are cluster-wide and survive
both.

### The functions

| Function | Returns |
|---|---|
| `reporting.summary()` | one row: facilities, patients, deceased, encounters, in progress, appointments, service requests, beds, beds occupied |
| `reporting.patients_by_gender()` | living patients per recorded gender |
| `reporting.patients_by_age_band()` | living patients per age band × gender |
| `reporting.registrations_by_day(from, to)` | registrations per IST day (default: last 90 days) |
| `reporting.encounters_by_facility()` | encounters per facility × class × status |
| `reporting.encounters_by_day(from, to)` | encounters started per IST day × class |
| `reporting.bed_occupancy()` | beds, occupied and occupancy % per facility |
| `reporting.appointments_by_day(from, to)` | bookings per IST day of the slot × status |
| `reporting.appointments_by_facility()` | bookings per facility × resource type × status (never per person) |
| `reporting.service_requests_by_category()` | service requests per category × status |

## The reports

| Page | Shows |
|---|---|
| **CARE at a glance** (`home.md`) | headline numbers, gender and age bands, encounters by class and status, bed occupancy |
| **Patients** (`patients.md`) | registrations per week over a year, gender and age bands |
| **Care delivery** (`care-delivery.md`) | encounters per week and per facility, beds, appointments, service requests |
| **About** (`about.md`) | what the site can and can't read |

Pages refresh their queries every 5 minutes while open (`layout.auto_refresh`).

## Adding a report

1. Need a number the functions don't give? Add a function to
   `k8s/care-analytics/reporting.sql` (aggregates only; follow the rules in
   its header), then run `just care-analytics-deploy` and
   `just care-analytics-sync`.
2. Write the page in `k8s/evidence/project/pages/<name>.md` and list it under
   `evidence-pages` in `k8s/evidence/kustomization.yaml`. ConfigMaps are flat,
   so keep pages in one directory.
3. `just evidence-validate` checks the page syntax with the pinned CLI in
   Docker, no database needed.
4. `just evidence-deploy`. The ConfigMap's hash changes and the pod rolls.

To try a query against the real role first, run SQL as `evidence_ro` from the
care Postgres pod (local socket):
`kubectl -n care exec -it deploy/postgres -- psql -U evidence_ro -d care`.

## Operations

```sh
just evidence-deploy     # manifests + sops secret
just evidence-validate   # page syntax check (docker)
just evidence-status
just evidence-logs
just evidence-secrets    # edit secrets/evidence.enc.yaml
just evidence-dns        # one-time: public DNS record
just care-analytics-sync # rebuild roles + reporting schema now
```

- **Container**: the image's `evidence serve`, with the project copied from
  the two ConfigMaps into an `emptyDir` first. Pages must sit under `pages/`,
  serve writes `.evidence/` caches, and ConfigMaps are flat and read-only.
  Root filesystem read-only, non-root, telemetry off.
- **Monitoring**: Gatus checks that the public front page renders *CARE at a
  glance*, which means its queries ran (public group, with certificate
  expiry), plus the in-cluster Service with the right Host header (internal
  group). A failing `care-analytics-sync` Job raises the default Job-failure
  alert. See [Monitoring](/platform/monitoring/).
