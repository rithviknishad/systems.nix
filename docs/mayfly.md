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
    srv -->|create ns + RoleBinding| inst
    srv -->|CNAME mf-*| cf[Cloudflare DNS API]
    reaper -->|delete record, then ns| inst
    reaper --> cf
    subgraph inst[ns mf-care-login-flow-k3x9]
        pg[(postgres emptyDir)]
        api[care-backend]
        cel[care-celery]
        fe[care-fe]
    end
    browser[Browser / Playwright] -->|https| edge[Cloudflare edge] --> tunnel[cloudflared catch-all] --> traefik[Traefik] --> inst
```

- **State lives on each instance namespace** (labels, annotations, a
  `mayfly-spec` ConfigMap). The server keeps no database and can restart at
  any time. `kubectl get ns -l mayfly.rithviknishad.dev/managed=true` is the
  inventory.
- **Provisioning** is a pipeline the template declares. CARE's: `migrate`
  Job, `seed` Job (`load_fixtures`), `snapshot` Job (copies the DB to a
  template database `care_seed`), then wait for the Deployments.
- **Fresh databases**: Postgres runs on `emptyDir`, so every instance starts
  empty and nothing outlives the namespace. `reset_database` recreates the DB
  from `care_seed` in about 10 seconds.
- **The reaper is a separate CronJob**, so instances expire even if the
  server is down.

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

## Limits

From the `mayfly-config` ConfigMap: TTL 2h by default, at most 24h per
request or extension, 72h in total; 3 live instances, 2 per owner; reaper
every 5 minutes. A cold CARE instance needs about 2 GiB. The cap is set by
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
```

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
| `k8s/mayfly/mayfly.yaml` | config, Deployment, Service, Ingress (gallery tile), reaper CronJob, NetworkPolicy |
| `k8s/mayfly/secret.example.yaml` | shape of `secrets/mayfly.enc.yaml` |
| `modules/cloudflared.nix` | `mayfly.rithviknishad.dev` + the `*.rithviknishad.dev` catch-all |
