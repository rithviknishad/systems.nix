---
title: Mayfly
layout: default
nav_order: 25
---

# Mayfly: throwaway CARE instances

[Mayfly](https://github.com/rithviknishad/mayfly) creates short-lived app
instances on the cluster, for agents over MCP and for people through a web
portal. Each instance gets its own `mf-*` namespace, a fresh database, a
public URL and an expiry time. A reaper deletes it, DNS record included, when
the time runs out. CARE is the first template; `hello` (one whoami pod) is
the smoke-test template.

| | |
|---|---|
| Portal | `https://mayfly.rithviknishad.dev` (GitHub sign-in, allowlist) |
| MCP | `https://mayfly.rithviknishad.dev/mcp` (bearer token) |
| REST | `https://mayfly.rithviknishad.dev/v1` (bearer token) |
| Health | `https://mayfly.rithviknishad.dev/health` (no auth, for Gatus) |
| Instances | `https://mf-<template>-<name>-<rand>.rithviknishad.dev` |

The engine, the templates, the portal, the CLI and the Claude Code plugin +
skill live in the mayfly repo, which publishes
`ghcr.io/rithviknishad/mayfly:latest` on every push to main. This repo holds
only the platform side: `k8s/mayfly/`, the tunnel rule, the secret and these
docs. The architecture and the phased plan are in the plan artifact linked
from the mayfly README.

## What runs where

```mermaid
flowchart LR
    agent[Agents: MCP] --> srv
    human[People: portal] --> srv
    cli[CLI / CI: REST] --> srv
    subgraph mayfly[ns mayfly]
        srv[mayfly server<br/>/mcp /v1 / /health]
        reaper[mayfly-reaper CronJob<br/>every 5 min]
    end
    subgraph mayfly
        pg[(mayfly-postgres<br/>goldens + one DB per instance)]
        warm[mayfly-warm CronJob<br/>every 6 h]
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
  `mayfly-spec` ConfigMap). The server keeps no database and can restart at
  any time. `kubectl get ns -l mayfly.rithviknishad.dev/managed=true` is the
  inventory.
- **One shared Postgres** (`mayfly-postgres`, `k8s/mayfly/postgres.yaml`)
  holds a database and a login role per instance, plus **golden** template
  databases: migrated and seeded, keyed by everything that decides their
  contents (backend image digest, components, the build Jobs' images and
  commands, fixture-time env). An instance whose key has a golden gets
  `CREATE DATABASE … TEMPLATE <golden>` (about a second) and skips
  migrations and fixtures. Otherwise its `migrate` and `seed` Jobs fill a
  build database, which Mayfly publishes as the golden, then clones.
- **Provisioning** is a pipeline the template declares. CARE's: `migrate`,
  `seed` (both golden steps, skipped on a warm start), then wait for the
  Deployments.
- **Measured in kind (2026-12-17)**: cold, building the golden, 476 s
  including the first pull of the CARE image (migrations ~5 min, fixtures
  ~3 min, publish + clone 2 s); **warm, 16 s** from create to ready;
  `reset_database` 14 s (7.9 s in Postgres, the rest restarting Redis and
  Celery).
- **Ready means reachable**: an instance is reported ready only once its
  public name is served by Cloudflare's own nameservers (queried directly).
  Looking a brand-new name up a moment too early gets NXDOMAIN cached by
  avocado's resolver (MagicDNS's upstream), which then can't reach the
  instance for a while. Live on 2026-12-17: warm create to ready, name
  resolvable, 17 s.
- **`mayfly-warm`** (CronJob, every 6 h) creates and destroys an instance
  for each `warm` target in the config, so a new `care:latest` gets its
  golden (and its image pulled onto the node) before an agent asks.
- **Isolation on the shared server**: instance roles aren't superusers,
  `CONNECT` is revoked from `PUBLIC` on every database, so an instance
  can't reach another instance's database or a golden. Golden steps run as
  a separate throwaway build role that never owns a database, because
  `REASSIGN OWNED` (used to hand table ownership over) also moves databases
  the role owns. Mayfly refuses to reassign from any role that does, and
  only ever drops `mf_*` / `golden_*` names.
- **The reaper is a separate CronJob**, so instances expire even if the
  server is down. It also drops databases and roles whose namespace is
  gone, and goldens beyond the newest 3 per template once unused for a
  week (never one a live instance resets to).

## Hosts and DNS

Names are **flat** (`mf-…rithviknishad.dev`) because Cloudflare's free
certificate covers `*.rithviknishad.dev` only. Host naming is a setting
(`hosts.strategy` in the `mayfly-config` ConfigMap): `nested`
(`<name>.care.mf.rithviknishad.dev`) is implemented and needs Advanced
Certificate Manager or a dedicated zone. Existing instances keep their names
when the strategy changes.

For every host Mayfly creates one **proxied CNAME** to the avocado tunnel
through the Cloudflare API, with the comment `mayfly:<namespace>`, and the
reaper deletes it. The tunnel's **catch-all rule** (`*.rithviknishad.dev`,
[Networking](networking.md#cloudflare-tunnel-public-access)) forwards every
such name to Traefik, so an instance never needs a `just deploy`.

{: .warning }
> **The Cloudflare token can edit the whole zone.** Cloudflare can't scope a
> token to some records, so Mayfly enforces it in code: it only creates or
> deletes names matching the host strategy (`mf-*.rithviknishad.dev`) whose
> record carries Mayfly's own comment, and re-reads a record before deleting
> it. A record named `mf-*` that someone made by hand is left alone.

## The fence

Mayfly runs arbitrary branches for agents, so its own reach is small:

| Layer | What | File |
|---|---|---|
| RBAC | Cluster-wide: namespaces + creating RoleBindings to `mayfly-instance`. Inside each instance: workload kinds, logs, events; it can create Secrets but never read them. Its own namespace: token Secrets. | `k8s/mayfly/rbac.yaml` |
| Admission | A ValidatingAdmissionPolicy limits every write by the mayfly ServiceAccount to managed `mf-*` namespaces (checked before *and* after, so it can't adopt a namespace by labelling it), Pod Security `baseline`/`restricted`, and RoleBindings to `mayfly-instance` for itself only. | `k8s/mayfly/fence-policy.yaml` |
| Per instance | ResourceQuota, LimitRange, default-deny NetworkPolicy (in: Traefik only; out: internet, not the cluster, LAN or tailnet), `automountServiceAccountToken: false`, PriorityClass `mayfly-low` | created by the engine |
| Templates | Only workload kinds; image allowlist; no host access; instance Ingresses never get `gethomepage.dev/*` tiles | the engine's policy pass |

The policy exists because of the [2026-08-31 incident](care.md#the-backup-pvc-must-outlive-its-namespace):
a reaper that deletes namespaces must not be able to touch `care` even with a
bug. It was tested in a kind cluster by impersonating the ServiceAccount:
deleting an unmanaged namespace, adopting one, binding `cluster-admin`,
writing into `kube-system` and reading any Secret were all refused.

`mayfly-low` has value `-10` and `preemptionPolicy: Never`: when avocado runs
short, instances are evicted first, and they never evict anything else.

{: .warning }
> **New pods can't talk for their first second.** k3s's network-policy
> controller (kube-router) adds a new pod's IP to the policy allow-lists a
> moment after the pod starts; until then its traffic is rejected, which
> looks like "connection refused" even though the target is up. Anything an
> instance runs must retry its first connection. The first CARE template's
> snapshot Job didn't (it ran `psql` immediately), so every attempt failed
> and the instance was marked failed (2026-12-17). Every Job now waits for
> its database first. kind's network-policy engine doesn't have this delay,
> so it only shows up on the real cluster.

## Limits

From the `mayfly-config` ConfigMap: TTL 2h by default, at most 24h per
request or extension, 72h in total; 3 live instances, 2 per owner; reaper
every 5 minutes. A CARE instance needs about 1.5 GiB now that Postgres is
shared (the shared server asks for 512 MiB, up to 2 GiB). The cap is set by
avocado's headroom and should rise once instances can run on the agent nodes
(they need registry-pulled images, which the CARE template already uses).

## People: the portal

Sign-in is GitHub OAuth; only logins in `auth.github_allowlist` (ConfigMap)
get in, re-checked on every request. Everyone on the list shares this one
Mayfly and sees every instance. The **Tokens** page mints personal bearer
tokens for agents (stored as SHA-256 hashes, one Secret each in the `mayfly`
namespace; revoke = delete).

To allow someone: add their GitHub login to the ConfigMap, bump
`checksum/config` on the Deployment, `just mayfly-deploy`.

## Agents: MCP + skill

```sh
just mayfly-mcp-add      # first setup on this machine, with the bootstrap token
# later, per host: a personal token from the portal's Tokens page
claude mcp add --scope user --transport http mayfly https://mayfly.rithviknishad.dev/mcp \
  --header "Authorization: Bearer <token>"
```

Or install the plugin (server + skill) from the mayfly repo:
`claude plugin marketplace add rithviknishad/mayfly`, then
`claude plugin install mayfly@mayfly`, with `MAYFLY_TOKEN` exported. The
skill tells agents the loop: reuse by owner (`<repo>@<branch>`), create,
`wait_until_ready`, `reset_database` between test runs, destroy when done.

## Setup and deploy

```sh
just mayfly-secrets   # created on first run with a random bootstrap token + session key;
                      # fill in CLOUDFLARE_DNS_TOKEN, CLOUDFLARE_ZONE_ID, GITHUB_CLIENT_ID/SECRET
just deploy           # once: the tunnel's catch-all rule (modules/cloudflared.nix)
just mayfly-dns       # once: CNAME for mayfly.rithviknishad.dev
just mayfly-deploy    # manifests + secret + roll
just mayfly-smoke     # hello instance end to end through DNS, tunnel and Traefik
```

- **Cloudflare token:** dashboard → My Profile → API Tokens → Create →
  *Edit zone DNS* template, zone `rithviknishad.dev` only. The zone ID is on
  the zone's Overview page (not secret).
- **GitHub OAuth app:** Settings → Developer settings → OAuth Apps; homepage
  `https://mayfly.rithviknishad.dev`, callback
  `https://mayfly.rithviknishad.dev/auth/github/callback`.
- **Images:** `ghcr.io/rithviknishad/mayfly` (server + reaper) and
  `ghcr.io/rithviknishad/mayfly-care-fe:<ref>` (care_fe with runtime config,
  built by the mayfly repo's `care-fe-image` workflow; daily for `develop`).
  Both packages must be public so the cluster pulls them without a secret.

Upgrades: push to the mayfly repo, wait for CI, `just mayfly-restart`.

## Operating it

```sh
just mayfly-status     # instances, server pod, reaper runs
just mayfly-logs       # server logs
just mayfly-reap-now   # run the reaper now
just mayfly-reap-all   # [confirm] kill switch: every instance + record
just mayfly-warm-now   # build/refresh the golden for today's images now
just mayfly-goldens    # golden databases: key data, created, last used, clones
```

The shared Postgres is disposable: if its volume is lost, `just
mayfly-deploy` brings up an empty one and the next instance (or
`mayfly-warm-now`) rebuilds the golden. Its superuser password lives only
in the in-cluster Secret `mayfly-postgres`.

Monitoring: Gatus probes `mayfly.mayfly.svc:8000/health` (internal) and
`https://mayfly.rithviknishad.dev/health` with a TLS check (public).
Instances aren't probed: they come and go by design.

## Files

| Path | What |
|---|---|
| `k8s/mayfly/namespace.yaml` | `mayfly` namespace, Pod Security `restricted` |
| `k8s/mayfly/priorityclass.yaml` | `mayfly-low` |
| `k8s/mayfly/rbac.yaml` | ServiceAccount, `mayfly` + `mayfly-instance` ClusterRoles, `mayfly-self` Role |
| `k8s/mayfly/fence-policy.yaml` | the ValidatingAdmissionPolicy + binding |
| `k8s/mayfly/mayfly.yaml` | config, Deployment, Service, Ingress (gallery tile), reaper + warm CronJobs, NetworkPolicy |
| `k8s/mayfly/postgres.yaml` | the shared Postgres StatefulSet, Service and its NetworkPolicy (Mayfly + `mf-*` namespaces only) |
| `k8s/mayfly/secret.example.yaml` | shape of `secrets/mayfly.enc.yaml` |
| `modules/cloudflared.nix` | `mayfly.rithviknishad.dev` + the `*.rithviknishad.dev` catch-all |
