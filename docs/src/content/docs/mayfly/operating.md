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
  (Secret `mayfly-postgres`) on the first run and keeps it after that. It
  isn't in sops: everything in that Postgres is disposable except the
  [audit log](#history-the-audit-log), whose nightly dump restores into a
  server with any password.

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
just mayfly-history    # the audit log, newest first (the portal's History page is the full view)
just mayfly-backup-now # dump the audit log now
```

The shared Postgres is disposable: if its volume is lost, `just
mayfly-deploy` brings up an empty one and the next instance (or
`mayfly-warm-now`) rebuilds the golden. The one exception is the audit log:
[restore it](#restoring-the-audit-log) from the newest nightly dump.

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
| History says the audit log isn't reachable | Same as above: it lives on the shared Postgres. Changes still go through meanwhile; each one's event is in the server log as an `audit-unsaved` JSON line, to insert by hand once Postgres is back. |

## History: the audit log

Every change anyone asks Mayfly for is recorded, kept forever, and shown on
the portal's [History page]({{brand.mayfly}}/history), newest first:
creating an instance (with the full request), extending it, resetting its
database or running another template action, destroying it (by a person,
an agent or the reaper, and why), and minting or revoking a token. Refused
and failed requests are rows too, so a create that hit the slot cap still
shows who tried and what they asked for. Reads (listing, logs, waiting)
aren't recorded.

| Column | What |
|---|---|
| `actor` | `github:<login>` (portal), `token:<name>` (MCP, REST, CLI) or `mayfly:reaper` |
| `token_creator`, `token_id` | for a personal token: who minted it, copied at request time so it survives a revoke |
| `via` | `portal`, `mcp`, `api`, `cli` (the `mayfly` CLI's user agent), `reaper` or `warm` |
| `action` | `create`, `extend`, `destroy`, `reset_database` (or another template action), `token.create`, `token.revoke` |
| `instance`, `owner`, `template` | what it was about |
| `ok`, `message` | how it went, and the error a refused request got |
| `detail` | JSON: the create request and what it resolved to (profile, TTL, pinned images, warm or cold database); old and new expiry on extend; on destroy, the reason and the instance's last state, timeline and stored request |

Picking a person on the History page also shows what their tokens did. A
gone instance's page (`/i/<id>`) shows its record instead of a bare "gone":
who made it and for whom, the request, the timeline as it ended, and every
change. A live instance's page lists its history under the logs.

- **Where:** table `events` in the `mayfly` database on `mayfly-postgres`,
  created by the engine on its first write. `CONNECT` on it is revoked from
  `PUBLIC`, so instance roles can't reach it, and the reaper's sweep only
  ever drops `mf_*` and `golden_*` names.
- **Kept forever:** nothing prunes it, and a trigger refuses `UPDATE`,
  `DELETE` and `TRUNCATE` on `events`. Removing rows on purpose means
  dropping that trigger by hand first.
- **Never in the way:** if Postgres is unreachable the request still goes
  through, and the server logs the event as one `audit-unsaved` JSON line
  instead (VictoriaLogs keeps 30 days).
- **Backed up:** the `mayfly-db-backup` CronJob (`k8s/mayfly/backup.yaml`,
  03:15) dumps the database to the `mayfly-db-backups` volume on
  `local-path-retain`, which outlives the namespace. Each dump holds the
  whole log, so dumps older than 14 days are pruned. `BackupCronJobStale`
  pages if it stops succeeding, and `just backups-status` lists the dumps
  with every other backup.

### Restoring the audit log

After the Postgres volume is lost and `just mayfly-deploy` has brought up an
empty one. Stopping the server first keeps it from recording into a fresh
database; whatever it recorded since the loss is dropped here (it is in the
server log too).

```sh
# on avocado
kubectl -n mayfly scale deploy/mayfly --replicas=0
kubectl -n mayfly exec statefulset/mayfly-postgres -- \
  psql -U postgres -c 'DROP DATABASE IF EXISTS mayfly WITH (FORCE)'
sudo cat /var/lib/rancher/k3s/storage/*_mayfly_mayfly-db-backups/mayfly-<date>.dump \
  | kubectl -n mayfly exec -i statefulset/mayfly-postgres -- pg_restore -U postgres -d postgres --create
kubectl -n mayfly scale deploy/mayfly --replicas=1
```

`--create` brings back the database with its revoked `CONNECT`, the
append-only trigger and the id sequence, so new events carry on numbering
after the last one (checked against a scratch Postgres 17).

## Removing Mayfly

`just mayfly-reap-all` (instances, records, databases), then delete
`k8s/mayfly/` from the cluster (`kubectl delete -k k8s/mayfly`, which takes
the Postgres volume with it; the audit log's dumps stay behind on the
retained `mayfly-db-backups` volume, a Released PV, until you delete it), the `mayfly` and `*.rithviknishad.dev` rules in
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
| `k8s/mayfly/backup.yaml` | the audit log's nightly dump: `mayfly-db-backup` CronJob + `mayfly-db-backups` PVC (`local-path-retain`) |
| `k8s/mayfly/secret.example.yaml` | shape of `secrets/mayfly.enc.yaml` |
| `secrets/mayfly.enc.yaml` | bootstrap MCP token, session key, Cloudflare token + zone ID, GitHub App client ID + secret |
| `modules/cloudflared.nix` | `mayfly.rithviknishad.dev` + the `*.rithviknishad.dev` catch-all |
| `k8s/monitoring/gatus.yaml` | the two Mayfly probes |
| `k8s/monitoring/backup-vmrules.yaml` | `BackupCronJobStale`, which covers `mayfly-db-backup` |
