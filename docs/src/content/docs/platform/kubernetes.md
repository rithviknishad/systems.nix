---
title: "Kubernetes (k3s)"
description: "avocado runs the k3s control plane (modules/k3s.nix) and nearly every workload. g8way, headless and mars join as tainted agents (modules/k3s-agent.nix) over the tailnet; see Cluster nodes for how scheduling works…"
sidebar:
  label: "Kubernetes"
  order: 8
---

`avocado` runs the [k3s](https://k3s.io) control plane (`modules/k3s.nix`)
and nearly every workload. g8way, headless and mars join as tainted **agents**
(`modules/k3s-agent.nix`) over the tailnet; see
[Cluster nodes](/platform/fleet/) for how scheduling works across them. Workloads
live under `k8s/`.

## The cluster

- **Role:** avocado is the only `server`, with `clusterInit = true`, so it
  runs embedded **etcd**. Agents carry the taint
  `rithviknishad.dev/opt-in=true:NoSchedule`; a workload runs there only
  with a matching toleration.
- **Networking:** every node's `node-ip` is its Tailscale IPv4 and flannel
  runs over `tailscale0` (`modules/k3s-common.nix`), so node addresses don't
  depend on LAN DHCP.
- **Token:** from sops (`k3s/token`) — any long random string; joining nodes
  reuse it (each host has a copy in its own `secrets/<host>.yaml`).
- **API cert:** issued for the tailnet name via `--tls-san=avocado` (and
  `avocado.local`), so remote `kubectl`/Lens over Tailscale trust it.
- **Kubeconfig mode:** `0640`.
- **Bundled add-ons left ON:** **Traefik** (ingress), **local-path**
  (default StorageClass), and **ServiceLB**.
- **On-box tooling:** `kubectl`, `helm`, `k9s`.

### Getting a kubeconfig

```sh
just kubeconfig   # writes ~/.kube/avocado with the server rewritten to `avocado`
export KUBECONFIG=~/.kube/avocado
kubectl get nodes
```

`just kubeconfig` copies `/etc/rancher/k3s/k3s.yaml` off the box and rewrites
`127.0.0.1` → `avocado` so it works from the Mac (or Lens).

## Storage

Everything uses the built-in **local-path** provisioner, which carves
PersistentVolumes out of the host filesystem under `/var` — i.e. on the ZFS
`rpool`. Consequences worth repeating:

- PVCs are **ReadWriteOnce** and node-local: a local-path volume is pinned
  to the node it was created on. Every PVC is on avocado except the backup
  target's, on g8way ([below](#restic-rest-server-off-box-backup-target--k8srestic)),
  and those of [ps5-watch](/services/ps5-watch/), [Garage](/services/garage/),
  [Blip](/services/blip/) and [Quits](/services/quits/), on mars: a healthy but single disk ([How scheduling works](/platform/fleet/#how-scheduling-works)).
- All PVC data on avocado sits on the **no-redundancy** [ZFS stripe](/platform/storage/). Capacity
  and disk health are alerted on by the [monitoring stack](/platform/monitoring/).

## Ingress model

Traefik is the single ingress controller. Both the [Cloudflare
Tunnel](/platform/networking/#cloudflare-tunnel-public-access) and Tailnet access funnel
to Traefik on `:80`, which routes by `Host` header. Each workload just declares
an `Ingress` with its public host. Public Ingresses also carry
`gethomepage.dev/*` annotations, which put a tile for the app on the
[app gallery](/services/apps/).

## Workloads

> Retired workloads (ESPHome, Formance Ledger, Bingo, OTS, self-hosted ntfy,
> Onam Pookalam, SigNoz) were removed in Oct 2026; see git history.

### Smoke test

The always-on `hello` sample (`k8s/sample.yaml`, at `hello.rithviknishad.dev`)
was retired in Dec 2026. To check the cluster and the public ingress path
end-to-end, run `just mayfly-smoke`: it creates a [Mayfly](/mayfly/overview/)
`hello` instance (one whoami pod), fetches its public URL and destroys it.

### Moments (Immich v4) — `k8s/moments/`

[Immich](https://immich.app) v4.0.1 at
`https://moments.rithviknishad.dev`, the photo and video library. Upstream images pinned by digest: `immich-server`, CPU
`immich-machine-learning`, Postgres 19 + VectorChord and Valkey, mirroring
upstream's compose file. Library and database PVCs are on
**`local-path-retain`**. System settings are declared in
`immich-config.yaml` (v4 locks them in the UI). Big uploads skip the tunnel
through a klipper LoadBalancer on `avocado:2283` (tailnet + LAN). A nightly
restic CronJob copies the library (minus regenerable thumbnails and
transcodes) to the [rest-server on g8way](#restic-rest-server-off-box-backup-target--k8srestic).
Default-deny ingress NetworkPolicies. `just moments-deploy`. Documented on
its own [Moments](/services/moments/) page.

### Immich (self-hosted photos, being phased out) — `k8s/immich/`

:::note[Newer version: Moments]
The original Immich 2.x at `photos.rithviknishad.dev`. The newer Immich v4
is [Moments](/services/moments/) at `moments.rithviknishad.dev`, and this
instance will be phased out. It stays exactly as it is until the owner says
to cut it over.

Since 2026-12-23 it's **frozen on v2.7.5**. `immich-server`,
`immich-machine-learning` and `redis` are pinned to the exact digests that
were running; Postgres's tag was already version-specific. Before that
they ran the floating `release` tag, which now points at v4. A reschedule
or image GC would have pulled v4 and run its migrations on this database,
unplanned. Don't bump them; retire instead.

**Retiring it** (only on the owner's word), in one change:

- redirect `photos.rithviknishad.dev` to `moments.rithviknishad.dev`
- remove `k8s/immich/`, the `photos` line in `modules/cloudflared.nix`, its
  Gatus probe, its app-gallery tile and `immich` in
  `PULSE_PUBLIC_NAMESPACES`
- delete every docs mention of `photos` / the old Immich, this section
  included, and its landing-page entry. Moments' own docs never refer to it,
  so they need no edit.

Deleting the `immich` namespace destroys its volumes (plain `local-path`),
and the space comes back only as the ZFS snapshots age out (up to 3 months).
:::

Deployed with kustomize (`kubectl apply -k k8s/immich`). Reachable at
`https://photos.rithviknishad.dev` once the tunnel route and ingress are live.

```mermaid
flowchart TB
    ing[Ingress: photos.rithviknishad.dev]
    ing --> server[immich-server :2283]
    server --> pg[(postgres :5432)]
    server --> redis[(redis :6379)]
    server --> ml[immich-machine-learning :3003]
    server --> lib[PVC immich-library 200Gi]
    pg --> db[PVC immich-db 20Gi]
```

| Component | Image | Storage |
|---|---|---|
| `immich-server` | `ghcr.io/immich-app/immich-server:v2.7.5@sha256:…` | `immich-library` PVC (200 Gi) at `/usr/src/app/upload` |
| `postgres` | `ghcr.io/immich-app/postgres:14-vectorchord…` | `immich-db` PVC (20 Gi) |
| `redis` | `redis:7@sha256:…` (7.4.9) | — |
| `immich-machine-learning` | `ghcr.io/immich-app/immich-machine-learning:v2.7.5@sha256:…` | `emptyDir` cache |

**Secrets:** the DB credentials come from a `Secret` named `immich-secret`
(consumed via `envFrom`). It is **not** committed — copy the template and fill a
real password:

```sh
cp k8s/immich/secret.example.yaml k8s/immich/secret.yaml   # gitignored
# edit DB_PASSWORD / POSTGRES_PASSWORD, then add `- secret.yaml` to kustomization.yaml
kubectl apply -k k8s/immich
kubectl -n immich get pods -w
```

The example secret wires `postgres` and `immich-server` together
(`DB_HOSTNAME=postgres`, `REDIS_HOSTNAME=redis`, matching DB user/name).

### CARE HMIS + TeleICU — `k8s/care/` + `k8s/care-teleicu/`

[Open Healthcare Network](https://ohc.network) CARE (Django API + React SPA +
VersityGW object storage + the care-abdm ABDM plug) plus the 10bedicu TeleICU layer (gateway middleware,
RTSPtoWeb stream server, devices micro-frontend, four mock ONVIF PTZ cameras on
pinned ClusterIPs + mock vitals devices). Deployed with kustomize + sops secrets (`just care-deploy`,
`just care-teleicu-deploy`); public at `https://care.rithviknishad.dev` (one
origin, path-routed by Traefik to the API, the ABDM MFE, the S3 buckets and
the SPA; + 4 sibling hosts). Five images are **built on the box with docker**
(`just care-images`, `just care-teleicu-images`) and imported into k3s's
containerd — upstream either publishes no image or bakes config/plugins in at
build time. Nightly `pg_dump` CronJobs back up both databases. Documented on
its own [CARE](/services/care/) page.

Throwaway CARE stacks for plug testing (passkey sign-in, for one) are
[Mayfly](/mayfly/overview/) instances, not namespaces here — see
[Templates → Image variants](/mayfly/templates/#image-variants-care-with-plugs).

### careapps (CARE plug host) — `k8s/careapps/`

A public static host for frontend-only CARE plugs (module-federation remotes):
one nginx pod over a box-built image that bakes in every plug, serving
`https://careapps.rithviknishad.dev/plugs/<name>/` with CORS `*` so any CARE
deployment can load them cross-origin through its `plug_config`
(`just careapps-image`, `just careapps-deploy`). Documented on its own
[careapps](/services/careapps/) page.

### ONVIF Console — `k8s/onvif-console/`

10bedicu's [onvif-console](https://github.com/10bedicu/onvif-console), a browser
tool for probing/PTZ-testing ONVIF cameras (Next.js UI + FastAPI sidecar on one
port). Deployed with kustomize (`just onvif-console-deploy`); public at
`https://onvif-console.rithviknishad.dev`. The image is **built on the box with
docker** (`just onvif-console-images`) and imported into k3s's containerd —
upstream publishes no image. Because the console has no auth and relays the
camera credentials you type in, its public host **must** sit behind Cloudflare
Access (create the Access app *before* the DNS route), so its
[uptime probe](/platform/monitoring/) hits the in-cluster Service, not the login-gated
edge. WebRTC live video (go2rtc) is omitted on
purpose (the tunnel can't carry its UDP media); the console falls back to ONVIF
snapshot polling, which is all the conformance/PTZ testing needs. Run history
is persisted server-side to a SQLite DB on the `onvif-console-data` PVC (the
backend keeps it per camera). Documented on its own
[ONVIF Console](/services/onvif-console/) page.

### Kite (Kubernetes dashboard) — `k8s/kite/`

[Kite](https://github.com/kite-org/kite), a modern Kubernetes dashboard (Go
server + SPA, live logs, web terminal, kubectl console). Deployed with kustomize
plus a sops-encrypted Secret (`just kite-deploy`); public at
`https://kite.rithviknishad.dev`. Kite is a **full cluster-admin console** — its
ServiceAccount uses a `["*"]` ClusterRole — so it gates itself with **GitHub
OAuth** (only the mapped GitHub user gets in), the one public workload that
carries its own login instead of a Cloudflare Access gate. OAuth and RBAC are
configured declaratively via a mounted `config.yaml` (read-only in the UI); the
GitHub client secret and a break-glass password inject from the sops Secret. Its
[uptime probe](/platform/monitoring/) hits the public `/healthz` (no auth on that path),
so it covers the full edge path + cert. Documented on its own [Kite](/services/kite/)
page.

### Attic (Nix binary cache) — `k8s/attic/`

[Attic](https://github.com/zhaofengli/attic), a self-hostable Nix binary cache
with global dedup + zstd compression. Unlike the OHC services, it uses the
**upstream image** (`ghcr.io/zhaofengli/attic`) directly — no build-on-box
step. A single `atticd` (API + garbage collector) is the whole cache: **SQLite**
plus a **`local`** NAR/chunk store, both on one 50 Gi PVC (no Postgres/MinIO).
Deployed with kustomize plus a sops-encrypted Secret (`just attic-deploy`).
Every operation is gated by **JWT tokens** minted with `atticadm`
(`just attic-token`). It is **not exposed publicly** — there is no Cloudflare
Tunnel entry; reach it only over Tailscale/LAN at `attic.avocado.local` (or
in-cluster at `http://atticd.attic.svc:8080`), which also sidesteps the edge's
~100 MB request-body cap on pushes. Its [uptime probe](/platform/monitoring/) hits the
token-less in-cluster root route. Documented on its own [Attic](/services/attic/) page.

### Zerodha Kite MCP server — `k8s/zerodha-kite/`

[`zerodha/kite-mcp-server`](https://github.com/zerodha/kite-mcp-server), a Go
[MCP](https://modelcontextprotocol.io) server exposing the **Kite Connect
trading API** to AI clients. Built by Nix (`pkgs/zerodha-kite`, `buildGoModule`
+ `dockerTools`) from the pinned `kite-mcp-server` flake input and preloaded
into k3s via `services.k3s.images` (`modules/zerodha-kite.nix`) during
`just deploy` — no registry involved. Runs in `hybrid` mode
(serves both `/mcp` and `/sse`). Exposed over the **tailnet only** at
`https://avocado.orthrus-bass.ts.net:8443`: the pod speaks plain HTTP on a
fixed **NodePort** (`30080`), and a **Tailscale `serve`** front door
(`modules/zerodha-kite.nix`) terminates TLS with the box's Let's Encrypt cert
and proxies to it — HTTPS is required because the Kite Connect **Redirect URL**
must be https, and the browser OAuth callback needs one real `host:port`. Port
8443 (not 443) because klipper already owns host `:80`/`:443` for Traefik. The
MagicDNS name resolves only inside the tailnet and the NodePort is firewalled
off the WAN/LAN. It carries the **full trading tool set** (real orders/GTTs),
so the tailnet-only exposure is the security boundary.
`KITE_API_KEY`/`SECRET` come from a sops Secret (`just zerodha-kite-deploy`).
Named `zerodha-kite` to avoid clashing with the Kite dashboard above.
Documented on its own [Zerodha Kite](/services/zerodha-kite/) page.

### Settle Up MCP server — `k8s/settle-up-mcp/`

[`rithviknishad/settle-up-mcp`](https://github.com/rithviknishad/settle-up-mcp),
a FastMCP (Python) [MCP](https://modelcontextprotocol.io) server exposing
**Settle Up shared expenses** to AI clients — 26 tools spanning groups, members,
transactions, balances, recurring templates and the change log, including
**destructive** ones (delete group/transaction/recurring, each gated by a
required `confirm` flag). Unlike the Kite MCP server above it is **not**
Nix-built: it is a first-party repo whose CI publishes a multi-arch image to
GHCR, so the pod pulls `ghcr.io/rithviknishad/settle-up-mcp:latest` with
`imagePullPolicy: Always` and `just settle-up-mcp-deploy` is the entire upgrade
path — no flake input, no `just deploy`. Serves **streamable HTTP only** (no
SSE) on `/mcp`, gated by a single static bearer token; `/health` is the one
token-less route, which is what lets the probes and Gatus check it without a
token in git. Exposed over the **tailnet only** at
`https://avocado.orthrus-bass.ts.net:10000` via the same NodePort
(`30800`) + **Tailscale `serve`** pattern as Kite — port 10000 because it is the
last of the three HTTPS ports `serve` allows (klipper owns `:443`, Kite took
tailnet-only is the security boundary: it is pointed at the **live**
Settle Up backend, can delete real groups and transactions, and holds the
account password.
Documented on its own [Settle Up](/services/settle-up-mcp/) page.

### suchi (document archive) — `k8s/suchi/`

[suchi](https://suchi.page), a self-filing document archive (OCR, Johnny.Decimal
filing, full-text search, mobile Companion app). Like Attic it uses the
**upstream image** directly — the `-full` variant (adds OCRmyPDF), pinned by
digest. One `suchi serve` process is the whole service: **SQLite +
content-addressed blobs + a credential key on one 50 Gi PVC**, single replica
with `Recreate`. Like CARE's database, its data PVC sits on
**`local-path-retain`**, so deleting the namespace can't destroy the archive.
No secret is needed: the first admin is created with a one-time setup token
from the logs. Public at `https://suchi.rithviknishad.dev` with its own auth
and **no** Cloudflare Access gate (the mobile app needs direct API access);
in-cluster at `http://suchi.suchi.svc:8000`. `just suchi-deploy`. Documented on
its own [suchi](/services/suchi/) page.

### restic rest-server (off-box backup target) — `k8s/restic/`

[rest-server](https://github.com/restic/rest-server) in namespace `restic`,
**pinned to g8way** (toleration + nodeSelector) with a `local-path-retain`
volume on g8way's own SSD: the first backup copy that isn't on avocado's
stripe. Upstream image pinned by digest. One htpasswd user per client
(`--private-repos`), capped at 150 GiB (`--max-size`), and a NetworkPolicy
that admits only the clients' backup Job pods. Clients encrypt with restic
before sending, so g8way holds only ciphertext. The htpasswd comes from
`secrets/restic.enc.yaml` (`just restic-deploy`). Details and trade-offs:
[Storage](/platform/storage/#off-box-backups-restic-to-g8way).

### Mailpit (SMTP sink) — `k8s/mailpit/`

[Mailpit](https://mailpit.axllent.org), a Mailtrap-style mail catcher: it
accepts all SMTP and shows it in a web inbox, delivering nothing for real. It is
the dev/staging mail sink for CARE stacks (today: the
[CARE box](/services/care-box/) on lumine). Upstream image
pinned by digest, single replica on a small disposable `local-path` PVC. SMTP
(`:1025`, AUTH-required, plaintext) and the inbox (`:8025`) sit on a klipper
**LoadBalancer**, so they are reachable in-cluster
(`mailpit.mailpit.svc.cluster.local`), on the tailnet (`avocado`) and on the
LAN. The inbox is also **public** at `https://mailpit.rithviknishad.dev`
(tunnel, no Access gate) and at `mail.avocado.local`, always behind a separate
basic-auth credential. SMTP is never public. Both password files come from
`secrets/mailpit.enc.yaml` (`just mailpit-deploy`). Documented on its own
[Mailpit](/services/mailpit/) page.

### Metabase (BI over CARE) — `k8s/metabase/` + `k8s/care-analytics/`

[Metabase](/services/metabase/) (open-source edition, `metabase` namespace) is
BI behind its own login at `https://metabase.rithviknishad.dev`, with its own
Postgres app database (`local-path-retain`). It reads CARE as `metabase_ro`
(`pg_read_all_data`, read-only) and was bootstrapped once over its API
(`just metabase-setup`). The role is kept by an hourly CronJob in
`k8s/care-analytics/` (namespace `care`). Secrets:
`secrets/{care-analytics,metabase}.enc.yaml`.

### Garage (vehicle mileage) — `k8s/garage/`

[Garage](/services/garage/) turns photos of the odometer and the pump into a
fuel log with mileage and spending analysis, at
`https://garage.rithviknishad.dev` behind its own passkeys. One pod **on mars**
with SQLite and the photos on a `local-path-retain` volume there, default-deny NetworkPolicies
in both directions, and a nightly restic backup to g8way. The image comes from
the garage repo's CI (`just garage-restart` to upgrade). Secret:
`secrets/garage.enc.yaml` (`just garage-deploy`).

### Blip (the day's tasks on a map) — `k8s/blip/`

[Blip](/services/blip/) shows tasks as missions on a map, at
`https://blip.rithviknishad.dev` behind its own login. Seven small pods, **all
on mars**: nginx, the API, an MCP server, two workers, Postgres
(`local-path-retain`) and Redis. `k8s/blip/base/` is the release's own copy of
its manifests (`just blip-upgrade <version>`, never edited here); the files
beside it add this cluster's settings, default-deny NetworkPolicies and a
nightly restic backup to g8way. Secrets: `secrets/blip.enc.yaml`
(`just blip-deploy`).

### Quits (splitting expenses) — `k8s/quits/`

[Quits](/services/quits/) splits a bill between friends from a photo of it, at
`https://quits.rithviknishad.dev`, where a group link lets people in. Built,
not deployed yet. It has Garage's shape: one pod **on mars** with SQLite and
the photos on a `local-path-retain` volume there, default-deny NetworkPolicies
in both directions, and a nightly restic backup to g8way. The image comes from
the quits repo's CI (`just quits-restart` to upgrade). Secret:
`secrets/quits.enc.yaml` (`just quits-secrets`, then `just quits-deploy`).

### ps5-watch (is the PS5 in its place?) — `k8s/ps5-watch/`

[ps5-watch](/services/ps5-watch/) is an experiment, and the first workload on
**mars**: it checks one spot through the physical TeleICU camera with a small
vision model (CPU only) and answers `GET /ps5`, in-cluster only. Gatus turns
that into the `home/ps5` entry on the status page. Stock `python:3.13-slim`;
an init container puts hash-pinned packages and the model on its volume, so
there is no image to build or import. Secret: `secrets/ps5-watch.enc.yaml`
(`just ps5-deploy`).

### Mayfly (throwaway CARE instances) — `k8s/mayfly/`

[Mayfly](https://github.com/rithviknishad/mayfly) creates short-lived app
instances (CARE first) for agents over MCP and people through a portal at
`https://mayfly.rithviknishad.dev`. Each instance is its own `mf-*`
namespace with its own database on a shared Postgres (`mayfly-postgres`,
cloned in seconds from a migrated + seeded "golden" template), a public
`mf-*.rithviknishad.dev` name (a Cloudflare CNAME Mayfly creates) and an
expiry; a reaper CronJob deletes it. Who asked for what is kept forever in
an audit log on the same Postgres (the `mayfly` database), dumped nightly by
`mayfly-db-backup` to a `local-path-retain` volume.
Its ServiceAccount is fenced by a **ValidatingAdmissionPolicy** to managed
`mf-*` namespaces, and instance pods run under the `mayfly-low`
PriorityClass, so they're evicted before any real workload. Image
`ghcr.io/rithviknishad/mayfly:latest` (`imagePullPolicy: Always`);
`just mayfly-deploy`. Documented on its own [Mayfly](/mayfly/overview/) page.

### Pulse (live summary for the landing page) — `k8s/pulse/`

One pod in namespace `pulse`: a writer that reads VMSingle, Gatus and the
namespace list every 15 s and atomically rewrites one JSON file, and nginx
serving only that file at `https://pulse.rithviknishad.dev/v1/pulse.json`,
rate-limited per client. Readers never trigger a query. Its ServiceAccount
can only list namespaces, and only the writer gets the token. Stock images
(`python:3.13-alpine`, `nginx-unprivileged`), no build; `just pulse-deploy`.
Documented on its own [Pulse](/platform/pulse/) page.

### App gallery (Homepage) — `k8s/homepage/`

[Homepage](https://gethomepage.dev) at `https://apps.rithviknishad.dev`: a
public launcher with one tile per public app, grouped (Personal, CARE,
Infrastructure, Dev Tools, TeleICU), plus live cluster and host stats. Tiles
are discovered from `gethomepage.dev/*` annotations on each app's Ingress,
using a read-only ClusterRole and k3s's bundled metrics-server. Stateless, with
no auth by design. `just apps-deploy`. Documented on its own
[Apps](/services/apps/#the-old-gallery-homepage) page, including exactly what it
makes public. The site's own [apps page](/apps/) is taking over from it.

## The monitoring workload

The largest thing on the cluster is the observability stack under
`k8s/monitoring/` (VictoriaMetrics + Grafana + logs + uptime). It has its own
deploy flow (helmfile + kustomize) and is documented separately on the
[Monitoring](/platform/monitoring/) page.
