---
title: "Templates and profiles"
description: "Fixture logins: admin / admin, and care-doctor, care-nurse, care-staff, care-admin, care-fac-admin, care-volunteer with Ohcn@123. They're public test credentials for synthetic data."
sidebar:
  order: 2
---

| Template | Profile | What you get |
|---|---|---|
| `care` | `playwright` (default) | SPA + API on one origin, fixtures, care_fe's Playwright CI settings (DEBUG on, no login rate limit, 60-min access tokens), CORS open to localhost |
| `care` | `playwright-backend` | API only, same settings; for a care_fe checkout's own Playwright suite (`REACT_CARE_API_URL=<instance>`) |
| `care` | `demo` | SPA + API + fixtures, production-like settings |
| `care` | `empty` | SPA + API on a migrated database, no fixtures, no users |
| `hello` | `default` | one whoami container; the smoke test |

Fixture logins: `admin` / `admin`, and `care-doctor`, `care-nurse`,
`care-staff`, `care-admin`, `care-fac-admin`, `care-volunteer` with
`Ohcn@123`. They're public test credentials for synthetic data.

Images: the backend is `ghcr.io/ohcnetwork/care:latest`, pinned to a digest
at create. The SPA is `ghcr.io/rithviknishad/mayfly-care-fe:<ref>`, built by
the mayfly repo's `care-fe image` workflow (daily for `develop`, on demand for
any ref). care_fe reads its API URL at container start, so one image serves
every instance. Both packages are public, so the cluster pulls them without
a secret.
