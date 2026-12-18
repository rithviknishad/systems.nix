---
title: "Operating Mayfly"
description: "Upgrades: push to the mayfly repo, wait for CI, just mayfly-restart. The reaper and warm CronJobs pull :latest on every run."
sidebar:
  order: 6
---

## Setup and deploy

```sh
just mayfly-secrets   # created on first run with a random bootstrap token + session key;
                      # fill in CLOUDFLARE_DNS_TOKEN, CLOUDFLARE_ZONE_ID, GITHUB_CLIENT_ID/SECRET
just deploy           # once: the tunnel's catch-all rule (modules/cloudflared.nix)
just mayfly-dns       # once: CNAME for mayfly.rithviknishad.dev
just mayfly-deploy    # manifests + secret + Postgres password (first run) + roll
just mayfly-warm-now  # build the first golden instead of waiting for mayfly-warm
just mayfly-smoke     # hello instance end to end through DNS, tunnel and Traefik
```

- **Cloudflare token:** dashboard → My Profile → API Tokens → Create →
  *Edit zone DNS* template, zone `rithviknishad.dev` only. The zone ID is on
  the zone's Overview page (not secret).
- **GitHub sign-in:** a GitHub App (Settings → Developer settings → GitHub
  Apps; the live one is `mayfly.rithviknishad.dev`), homepage
  `https://mayfly.rithviknishad.dev`, callback
  `https://mayfly.rithviknishad.dev/auth/github/callback`, no permissions
  and no webhook. It must be **public** (the app's Advanced tab → Make
  public): a private app lets only its owner sign in, and everyone else gets
  GitHub's 404. Public only means anyone *can* authorize it; the allowlist
  still decides who gets in. A classic OAuth App with the same homepage and
  callback works too.
- **Postgres password:** `just mayfly-deploy` generates it in-cluster
  (Secret `mayfly-postgres`) on the first run and keeps it after that.
  Everything in that Postgres is disposable, so it isn't in sops.

Upgrades: push to the mayfly repo, wait for CI, `just mayfly-restart`. The
reaper and warm CronJobs pull `:latest` on every run.

## Operating it

```sh
just mayfly-status     # instances, server pod, reaper runs
just mayfly-logs       # server logs
just mayfly-reap-now   # run the reaper now
just mayfly-reap-all   # [confirm] kill switch: every instance, record and database
just mayfly-warm-now   # build/refresh the golden for today's images now
just mayfly-goldens    # golden databases: key data, created, last used, clones
```

The shared Postgres is disposable: if its volume is lost, `just
mayfly-deploy` brings up an empty one and the next instance (or
`mayfly-warm-now`) rebuilds the golden.

**Monitoring.** Gatus probes `mayfly.mayfly.svc:8000/health?deep=1`
(internal; includes the shared Postgres, which Gatus can't reach itself) and
`https://mayfly.rithviknishad.dev/health` with a TLS check (public).
Instances aren't probed: they come and go by design, and probes would page on
every expiry. A server restart shows as one failed check (the Deployment uses
`Recreate`, so there's a gap of a few seconds).

### Troubleshooting

| Symptom | Look at |
|---|---|
| An instance is `failed` | `get_instance` / `wait_until_ready` list the problems, warning events and log tails; `get_logs <id> <component>` shows every container. A failed instance still holds a slot: destroy it once read. |
| A golden step (`migrate`, `seed`) fails | Its Job's logs. A failed build leaves no golden, so the next instance with that key builds again. |
| `reset_database` refuses | The instance has no golden yet (still building, or the build failed). Destroy and recreate it. |
| Someone on the allowlist gets GitHub's 404 at sign-in | The GitHub App is private, so only its owner can authorize it. [Make it public](#setup-and-deploy); `curl -s -o /dev/null -w '%{http_code}' https://api.github.com/apps/mayfly-rithviknishad-dev` answers 200 once it is (404 while private). Mayfly's own "not on the allowlist" page is a different problem: [add the login](/mayfly/using/#people-the-portal). |
| An instance URL doesn't resolve on avocado | Something looked the name up before it existed and avocado's resolver cached NXDOMAIN. Wait for the instance to be ready before using its URL; to check it anyway, `dig @1.1.1.1 <host>` and `curl --resolve`. |
| Creates say the shared Postgres isn't configured | `database.host` in the ConfigMap or the `mayfly-postgres` Secret is missing; `just mayfly-deploy`. |
| `/health?deep=1` is 503 | `kubectl -n mayfly get pods` and the `mayfly-postgres-0` logs. |

## Removing Mayfly

`just mayfly-reap-all` (instances, records, databases), then delete
`k8s/mayfly/` from the cluster (`kubectl delete -k k8s/mayfly`, which takes
the Postgres volume with it), the `mayfly` and `*.rithviknishad.dev` rules in
`modules/cloudflared.nix` (+ `just deploy`), the `mayfly.rithviknishad.dev`
CNAME, the Gatus probes, the recipes, `secrets/mayfly.enc.yaml` and its
`.sops.yaml` rule, and the pages that link here.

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
| `secrets/mayfly.enc.yaml` | bootstrap MCP token, session key, Cloudflare token + zone ID, GitHub App client ID + secret |
| `modules/cloudflared.nix` | `mayfly.rithviknishad.dev` + the `*.rithviknishad.dev` catch-all |
| `k8s/monitoring/gatus.yaml` | the two Mayfly probes |
