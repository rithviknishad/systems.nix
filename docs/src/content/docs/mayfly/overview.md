---
title: "Mayfly: throwaway CARE instances"
description: "Mayfly creates short-lived app instances on the cluster, for agents over MCP and for people through a web portal. Each instance gets its own mf- namespace, its own database on a shared Postgres, a…"
sidebar:
  label: "Overview"
  order: 1
---

[Mayfly](https://github.com/rithviknishad/mayfly) creates short-lived app
instances on the cluster, for agents over MCP and for people through a web
portal. Each instance gets its own `mf-*` namespace, its own database on a
shared Postgres, a public URL and an expiry time. A reaper deletes it, DNS
record and database included, when the time runs out. CARE is the first
template; `hello` (one whoami pod) is the smoke-test template.

| | |
|---|---|
| Portal | `https://mayfly.rithviknishad.dev` (GitHub sign-in, allowlist) |
| MCP | `https://mayfly.rithviknishad.dev/mcp` (bearer token) |
| REST | `https://mayfly.rithviknishad.dev/v1` (bearer token) |
| Health | `https://mayfly.rithviknishad.dev/health` (no auth; `?deep=1` also checks Postgres) |
| Instances | `https://mf-<template>-<name>-<rand>.rithviknishad.dev` |

The engine, the templates, the portal, the `mayfly` CLI and the Claude Code
plugin + skill live in the mayfly repo, which publishes
`ghcr.io/rithviknishad/mayfly:latest` on every push to main; its README
covers the engine's internals and how to write a template. This repo holds
only the platform side: `k8s/mayfly/`, the tunnel rule, the secret and these
docs.

**Status:** live since 2026-12-17 (a Postgres per instance at first; the
shared Postgres and golden databases replaced it later that day).

## What runs where

```mermaid
flowchart LR
    agent[Agents: MCP] --> srv
    human[People: portal] --> srv
    cli[CLI / CI: REST] --> srv
    subgraph mayfly[ns mayfly]
        srv[mayfly server<br/>/mcp /v1 / /health]
        reaper[mayfly-reaper CronJob<br/>every 5 min]
        warm[mayfly-warm CronJob<br/>every 6 h]
        pg[(mayfly-postgres<br/>goldens + one DB per instance<br/>+ the audit log)]
    end
    srv -->|create ns + RoleBinding| inst
    srv -->|CNAME mf-*| cf[Cloudflare DNS API]
    srv -->|CREATE DATABASE … TEMPLATE golden| pg
    reaper -->|delete record, DB, then ns| inst
    reaper --> cf
    subgraph inst[ns mf-care-login-flow-k3x9]
        api[care-backend]
        cel[care-celery]
        fe[care-fe]
        rds[redis]
    end
    api & cel --> pg
    browser[Browser / Playwright] -->|https| edge[Cloudflare edge] --> tunnel[cloudflared catch-all] --> traefik[Traefik] --> inst
```

- **State lives on each instance namespace** (labels, annotations, a
  `mayfly-spec` ConfigMap), so the server can restart at any time.
  `kubectl get ns -l mayfly.rithviknishad.dev/managed=true` is the inventory.
- **History outlives instances.** Every change (create, extend, reset,
  destroy, tokens), who asked for it and through which door, lands in an
  append-only table in the `mayfly` database on the shared Postgres, kept
  forever and backed up nightly. See
  [History: the audit log](/mayfly/operating/#history-the-audit-log).
- **One shared Postgres** (`mayfly-postgres`, `k8s/mayfly/postgres.yaml`)
  holds a database and a login role per instance, plus **golden** template
  databases: migrated and seeded, keyed by everything that decides their
  contents (backend image digest, components, the build Jobs' images and
  commands, fixture-time env). An instance whose key has a golden gets
  `CREATE DATABASE … TEMPLATE <golden>` (about a second) and skips
  migrations and fixtures. Otherwise its `migrate` and `seed` Jobs fill a
  build database, which Mayfly publishes as the golden, then clones.
- **Provisioning** is a pipeline the template declares, run by a loop in the
  server that only touches an instance once create has applied everything.
  CARE's: `migrate`, `seed` (both golden steps, skipped on a warm start),
  then wait for the Deployments.
- **Ready means reachable**: an instance is reported ready only once its
  public name is served by Cloudflare's own nameservers (queried directly).
  Looking a brand-new name up a moment too early gets NXDOMAIN cached by
  avocado's resolver (MagicDNS's upstream), which then can't reach the
  instance for a while.
- **`mayfly-warm`** (CronJob, every 6 h) creates and destroys an instance for
  each `warm` target in the config (outside the caps), so a new
  `care:latest` gets its golden, and its image pulled onto avocado, before an
  agent asks.
- **The reaper is a separate CronJob**, so instances expire even if the
  server is down. It also drops databases and roles whose namespace is gone
  (re-checking the namespace right before each drop), and goldens beyond the
  newest 3 per template once unused for a week (never one a live instance
  resets to).

### Timings

| | Where | Time |
|---|---|---|
| Warm create, golden exists | live, 2026-12-17 | **17 s** to ready, database cloned in 1.2 s |
| Cold create, builds the golden | live, 2026-12-17 (`just mayfly-warm-now`) | 431 s |
| Cold create on a fresh node | kind | 476 s, including the first pull of the CARE image |
| `reset_database` | live | 7 s (2.8 s in Postgres; the rest restarts Redis and Celery) |
| Before golden databases | live | ~8 min for every instance |
