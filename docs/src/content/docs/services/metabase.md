---
title: "Metabase — BI over CARE and any Postgres"
description: "Metabase (open-source edition) at metabase.rithviknishad.dev: questions and dashboards over the CARE database as a read-everything, read-only role, behind Metabase's own login. Bootstrapped over its API, then edited in the UI."
sidebar:
  label: "Metabase"
  order: 13
---

[Metabase](https://www.metabase.com) (open-source edition) is the BI tool for
exploring data on the cluster: ad-hoc questions, SQL, dashboards, and public
links to share them. It is deliberately not tied to CARE. The CARE database on
avocado is its first data source, **CARE (avocado)**, and any other Postgres
the cluster can reach can be added in Admin › Databases.

Its sibling, [Evidence](/services/evidence/), serves fixed, public reports
written as code. Metabase is for exploring, and it sits behind a login.

```mermaid
flowchart LR
    user[Browser] -->|https metabase.rithviknishad.dev| cf[Cloudflare edge + tunnel]
    cf --> traefik[Traefik]
    traefik -->|:3000| mb[metabase]
    mb --> appdb[(postgres - app db<br/>PVC metabase-db 5Gi, retain)]
    mb -->|metabase_ro, read-only| care[(care postgres<br/>namespace care)]
    sync[care-analytics-sync CronJob] -.->|creates role + password| care
    gatus[Gatus] -->|/api/health| mb
```

| | |
|---|---|
| URL | `https://metabase.rithviknishad.dev`. Before DNS, or as a fallback: `just metabase-ui` → `http://localhost:3000` |
| Image | `metabase/metabase:v0.64.14` (the 0.64 LTS line) |
| App database | Postgres 17 in the namespace, PVC `metabase-db` (5 Gi, `local-path-retain`) |
| Data source | **CARE (avocado)**: `postgres.care.svc.cluster.local`, database `care`, role `metabase_ro`, schema `public` only |
| Secret | `secrets/metabase.enc.yaml` → k8s Secret `metabase-secret` |
| Manifests | `k8s/metabase/` (+ the role in `k8s/care-analytics/`) |

## Exposure and login

The host is public through the [Cloudflare Tunnel](/platform/networking/#cloudflare-tunnel-public-access)
with **no Cloudflare Access gate**. That was a deliberate choice: public
dashboard links have to work for people with no account. Metabase's own login
is therefore the only gate:

- **The first-run setup never touches the internet.** An unclaimed Metabase
  hands out a setup token, which is how the pre-auth remote code execution of
  2023 (CVE-2023-38646) worked. `just metabase-setup` claims the instance
  over the in-cluster Service, and only then does `just metabase-dns` create
  the public record.
- `MB_PASSWORD_COMPLEXITY=strong`.
- **Keep the image current.** With nothing in front of it, staying patched is
  the main defence. Check [releases](https://github.com/metabase/metabase/releases)
  when you touch it.
- **Raw SQL is for admins.** `metabase_ro` can read every table, password
  hashes included (see [below](#what-it-can-read)). Leave native-query
  permission with the Administrators group, and give anyone else curated
  questions only.

The admin account is `admin@rithviknishad.dev`; its password is
`ADMIN_PASSWORD` in `secrets/metabase.enc.yaml`. Add people in Admin › People.

### Public links

`MB_ENABLE_PUBLIC_SHARING=true`, but nothing is public until an admin creates
a link (a question or dashboard › Sharing › Create a public link). Anyone with
that link sees the results without logging in. Public links only run that
question's saved query (visitors can't send their own SQL), so
they are safe on top of a read-everything role, as long as the question itself
shows only what you want public. Share aggregates, not patient rows. Admin ›
Settings › Public sharing lists every live link.

## What it can read

`metabase_ro` is created and kept in sync by the `care-analytics-sync`
CronJob in the `care` namespace (`k8s/care-analytics/roles.sql`, every 15
minutes):

- `pg_read_all_data`: **every table in every schema**. That's the user's choice
  (2026-12-23) over hand-picked grants, which would be lost on every
  `just care-db-reset` / `care-db-restore`. A role is cluster-wide, so it
  survives both.
- `default_transaction_read_only = on`: it can't write, even by accident.
- `statement_timeout = 60s`, at most 10 connections, and Metabase's own pool
  capped at 5 (`MB_JDBC_DATA_WAREHOUSE_MAX_CONNECTION_POOL_SIZE`). CARE's API
  copies production's tight probe timings ([CARE](/services/care/#architecture)),
  so a runaway report must not hold its Postgres.

The password lives twice: as `METABASE_RO_PASSWORD` in
`secrets/care-analytics.enc.yaml` (the role) and as `CARE_RO_PASSWORD` in
`secrets/metabase.enc.yaml` (used once, by setup). Metabase itself stores the
connection, encrypted with `MB_ENCRYPTION_SECRET_KEY`, in its app database.
To rotate it, change both sops files, run `just care-analytics-deploy` and
`just care-analytics-sync`, then update the password under Admin › Databases ›
CARE (avocado).

## Setup over the API (not declarative)

Metabase's declarative features all need a paid plan: the config file
(`config.yml`), serialization (YAML export/import) and remote sync (content in
git). The open-source edition is set up in two layers instead:

1. **Settings as environment variables** in the `metabase-env` ConfigMap:
   site URL, report timezone `Asia/Kolkata`, public sharing, password
   complexity, no telemetry, no update checks, no sample content. Environment
   variables override the admin UI and are not written to the app database,
   so these stay in the repo.
2. **Everything else through the REST API, once.** `just metabase-setup` runs
   `k8s/metabase/setup/setup.py` as a Job inside the namespace (so no
   password leaves the cluster). It only **creates what's missing** and never
   overwrites something edited in the UI, so re-running it is safe:
   - the admin user (only while Metabase is unclaimed);
   - the **CARE (avocado)** data source;
   - the **CARE › Overview › CARE overview** dashboard: ten aggregate
     questions (patients, encounters in progress, bed occupancy,
     appointments, gender and age bands, encounters by class and status,
     registrations per IST day, encounters per facility);
   - **CARE › care_analytics_sql**: every query in
     [ohcnetwork/care_analytics_sql](https://github.com/ohcnetwork/care_analytics_sql),
     pinned to a commit (`CAS_REF` in `setup/job.yaml`), as a native question
     in a collection tree that mirrors the repo's folders. Each one is run once
     and its result logged.

After that, Metabase is edited in the UI like any other, and its state is
whatever its app database holds.

### The care_analytics_sql import

The upstream files are Metabase native queries written for other CARE
deployments (the `_ssmm`, `_pallium` and `_kc` suffixes). The import:

- takes the first SQL block of each file as the question and later blocks as
  `— drill-down` questions;
- **strips the optional filters**. Upstream keeps its `[[AND {{var}}]]`
  clauses inside SQL comments, so as committed they never apply anyway. The
  questions therefore run unfiltered. Re-adding a filter means writing the
  clause and mapping its variable in the question editor.

### What the upstream queries do here

First import, 2026-12-23, at `a67e79a`: 40 files, 44 questions (4 of them
drill-downs). **Every query parses and runs on `develop`**: no table or column
they use has gone. 16 return data and 28 come back empty or zero. Why the
empties, and what to fix before trusting a number:

- **Ids from other deployments.** 33 of the 44 hard-code ids that mean
  something only on SSMM, Pallium or KC:
  - patient-identifier configs `21`, `4` and `5`;
  - resource categories `17`, `18`, `32`, `49`–`52`, `57`, `62` and `75`;
  - facility `11`, supplier `20697`, users `247` and `80`;
  - locations `300`, `19` and `44`;
  - questionnaires `17`, `42` and `69`.

  Category `6` exists here but means *Consumables*, so two of the tax checks
  quietly test the wrong category. Point a query at this instance's ids
  (Lab Tests is category `1`) and it fills in: `labtest_revenue` gives a real
  total.
- **Legacy values.**
  - `users_user.user_type = 'doctor'` matches nobody on `develop`, because
    roles live in facility-organization membership now. That's why
    *Appointments per Doctor* is empty.
  - Gender `'Other'` is never stored: `develop` writes
    `male`/`female`/`non_binary`/`transgender`. So *Gender Split* puts 3 of
    the 10 patients in a NULL bucket.
- **Counts that can inflate.**
  - The 13 queries that join `emr_patientidentifier` never filter its
    `deleted` flag, so a re-entered identifier duplicates the patient's rows.
  - `mostsold` multiplies each dispense by the number of product batches
    that share a charge-item definition.
- **Smaller traps.**
  - Several queries have no soft-delete filter; *Total Patients Registered*
    has none at all.
  - `!= 300`, `NOT IN (19, 44)` and `cgst_factor != 9` silently drop NULL rows.
  - Revenue counts refund invoices as revenue.
  - `discharged_but_incomplete` shifts its one-day cut-off by 5.5 hours.
  - No query scopes by facility.
- **Thin demo data.** This instance has 10 patients and 10 encounters, and no
  medication dispenses, questionnaire responses or service requests, so
  queries over those tables are empty here whatever their SQL.

The aggregate *CARE overview* dashboard and Evidence's reports are written
against this instance, so they avoid all of the above.

## Operations

```sh
just metabase-deploy     # manifests + sops secret
just metabase-setup      # API bootstrap Job (idempotent, create-only)
just metabase-status
just metabase-logs       # or: just metabase-logs postgres
just metabase-ui         # port-forward to http://localhost:3000
just metabase-secrets    # edit secrets/metabase.enc.yaml
just metabase-dns        # one-time: public DNS record (AFTER setup)
```

- **Upgrades** migrate the app database one way only. Before bumping the
  image, take a dump: `kubectl -n metabase exec deploy/postgres -- pg_dump -U
  metabase -Fc metabase > metabase-before-upgrade.dump` (on avocado, not into
  the repo).
- **Backups**: none beyond the [ZFS snapshots](/platform/storage/) of the
  volume, by choice for now. The volume is `local-path-retain`, so deleting
  the namespace doesn't delete dashboards.
- **After `just care-db-reset` / `care-db-restore`**, run Admin › Databases ›
  CARE (avocado) › *Sync database schema now*. Questions written in SQL don't
  care. Questions built in the visual editor point at Metabase's internal
  table ids, so check them.
- **Monitoring**: Gatus probes `https://metabase.rithviknishad.dev/api/health`
  (public group, with certificate expiry) and the Service's `/api/health`
  (internal group). See [Monitoring](/platform/monitoring/).
