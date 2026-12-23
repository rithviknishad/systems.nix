---
title: "Moments — the Immich v4 photo library"
description: "Moments is Immich v4 at moments.rithviknishad.dev for RAW+JPEG photos and 4K video: Postgres 19, Valkey and CPU machine learning on avocado, with big uploads over the tailnet and nightly restic backups to g8way."
sidebar:
  label: "Moments"
  order: 12
---

Moments is an [Immich](https://immich.app) **v4** photo and video library,
built on 2026-12-22 under `k8s/moments/` and public at
**`https://moments.rithviknishad.dev`**. The library is uploaded from the
original files.

The library is mostly Sony a6700 RAW+JPEG pairs and 4K XAVC S-I video, plus
iPhone ProRes clips. That shaped three choices below: big uploads skip the
tunnel, every 4K clip gets a 1080p playback copy, and disk space is watched
closely.

## Shape

```mermaid
flowchart TB
    browser[Browser / mobile app] -->|https| edge[Cloudflare edge]
    edge --> cd[cloudflared] --> traefik[Traefik :80]
    importer[Bulk import, big videos] -->|http, tailnet or LAN| lb[avocado:2283 - klipper LB]
    traefik -->|moments.rithviknishad.dev| svc[Service immich-server :2283]
    lb --> svc
    svc --> server[immich-server v4.0.1]
    server --> pg[postgres 19 + VectorChord]
    server --> valkey[valkey 9]
    server --> ml[immich-machine-learning :3003]
    server --> lib[(PVC moments-library<br/>local-path-retain)]
    pg --> db[(PVC moments-db<br/>local-path-retain)]
    backup[moments-backup CronJob 03:30] -->|restic, read-only| lib
    backup -->|encrypted| rs[rest-server on g8way]
```

| Component | Image (pinned by digest) | Storage |
|---|---|---|
| `immich-server` | `ghcr.io/immich-app/immich-server:v4.0.1` | `moments-library` at `/data` (retain), `moments-cache` at `/cache` (v4's new mount; re-downloadable) |
| `immich-machine-learning` | `ghcr.io/immich-app/immich-machine-learning:v4.0.1` (CPU) | `moments-ml-cache` at `/cache` (models) |
| `postgres` | `ghcr.io/immich-app/postgres:19-vectorchord1.5.0` | `moments-db` at `/var/lib/postgresql` (retain) |
| `valkey` | `valkey/valkey:9` (upstream compose's digest) | `emptyDir` (job queue only) |
| `moments-backup` | `restic/restic:0.20.0` | reads `moments-library`; writes to [g8way](#backups) |

All four long-running pods stay on avocado. The library and database
volumes use `local-path-retain`, so `kubectl delete ns moments` can't take
them (see [Storage](/platform/storage/#backup-volumes-and-reclaim-policy)).
Postgres mounts the image's own volume path, `/var/lib/postgresql`, rather
than the compose file's `/data` path. The cluster then sits in
`19/docker/`, where the next major upgrade (the `-upgrade` image) expects
to find it.

## Access

| Path | Use | Limits |
|---|---|---|
| `https://moments.rithviknishad.dev` | browsing, sharing, the mobile app away from home | Cloudflare's free plan rejects any request **over ~100 MB**. Traefik also gives a request 60 s to arrive. |
| `http://avocado:2283` (tailnet), or avocado's LAN IP on port 2283 | bulk imports, big videos, the mobile app at home | none. Plain HTTP, but tailnet traffic is WireGuard-encrypted |
| `http://immich-server.moments.svc:2283` | in-cluster (Gatus) | — |
| `just moments-ui` → `http://localhost:2283` | break-glass port-forward | — |

The tailnet/LAN port works like [Mailpit](/services/mailpit/)'s: a klipper
`LoadBalancer`, bound on avocado only (the agents are tainted).

Immich's **own accounts and passkeys** are the only gate. There is no
Cloudflare Access in front, because the mobile app calls the API directly
(same reasoning as [suchi](/services/suchi/)). Immich has no self sign-up,
and the admin creates every account.

v4 rejects cookie-authenticated requests from another origin. The tunnel
and Traefik pass the original `Host` through unchanged, so the web app's
origin matches.

## Settings live in the repo

v4 layers its settings: built-in defaults, then the web UI, then a config
file, then `IMMICH_CONFIG_*` variables. `k8s/moments/immich-config.yaml` is
that file, mounted through a hashed ConfigMap, so editing it and running
`just moments-deploy` rolls the server. **Every key it sets is locked in
Administration > Settings**, and everything else stays editable there. It
sets only what the rest of the stack depends on or what must be right
before the first upload:

- **`server.externalDomain`**: the public URL, for share links.
- **`machineLearning.urls`**: the in-cluster ML service.
- **`backup.database`**: Immich's own DB dump at 02:00 (keep 14) into
  `/data/backups`, done before the 03:30 off-box backup picks it up.
- **`storageTemplate`**: on from the start, so originals land in
  `library/<user>/<year>/<date>/<file>`. A restored backup is then a
  browsable photo tree even without the database. Turning it on later would
  move every file once.
- **`ffmpeg.transcode: optimal`, `targetResolution: "1080"`.** Under
  Immich's default policy, XAVC S-I (H.264 4:2:2 10-bit) and ProRes are
  always transcoded. Plain 4K XAVC S (8-bit 4:2:0 H.264) would not be, and
  would stream at its full bitrate through the tunnel. `optimal` gives every
  4K clip a 1080p H.264 copy for playback; originals are never touched.
  Transcoding is software-only: Kaby Lake's QuickSync can't decode H.264
  4:2:2 or ProRes, which are the expensive clips.

The server and ML pods are each capped at 3 of avocado's 8 threads, so the
first import (thumbnails, faces, smart search, OCR, transcodes) runs for
hours without starving CARE and the rest.

## First deploy

Order matters: the admin account must exist **before** the public name
does, because Immich's first sign-up becomes admin.

1. `just restic-deploy`. The [backup target](/platform/storage/#off-box-backups-restic-to-g8way)
   on g8way. `just restic-status` should show it Running on g8way.
2. `just moments-deploy`. On the first run the pods wait for the Secret,
   then start. Postgres initialises and the server runs every migration
   (its startup probe allows 10 minutes). `just moments-status`.
3. Open `http://avocado:2283` over the tailnet and **create the admin
   account**.
4. `just moments-dns`. This creates the CNAME. The tunnel's
   `*.rithviknishad.dev` catch-all already routes the name, so no host
   deploy is needed. The explicit entry in `modules/cloudflared.nix` goes
   live with the next `just deploy`, whenever that happens.
5. `just mon-deploy`. Adds the Gatus probes and the backup alerts. The app
   gallery tile appears on its own once the Ingress exists.
6. Smoke test:
   - web login, and live updates (they ride a websocket)
   - adding a passkey
   - mobile app login and one photo upload
   - one video over 100 MB through the public URL. It's expected to fail
     unless the app uses v4's new resumable uploads, which is unconfirmed;
     the answer decides how the phone should upload away from home.
7. `just moments-backup-now`, then `just moments-restic snapshots`. Proves
   the backup path end to end.

## Uploading the library

- **Bulk import** from the original files goes to `http://avocado:2283`,
  never through the tunnel. Use an API key (Account Settings > API Keys).
  [immich-go](https://github.com/simulot/immich-go) can stack each RAW+JPEG
  pair into one asset (see `immich-go upload from-folder --help`). As of
  2026-12-22 its newest release names Immich v3 support, not v4, so try it
  on a small folder first. Immich's own CLI (`immich upload --recursive`)
  certainly matches the server, but doesn't stack.
- **The mobile app** must be a v4-compatible version (a v2 app can't talk to
  a v4 server). Its server URL is `https://moments.rithviknishad.dev`. Its
  automatic URL switching can use `http://avocado:2283` on the home Wi-Fi or
  over Tailscale, which keeps ProRes and 4K uploads off the tunnel.
- **Let the first import finish overnight.** Job progress is under
  Administration > Job Queues.

## Capacity

**Budget: 150 GB on avocado** for now (decided 2026-12-23), to be expanded
later if needed. That's everything the library volume holds: originals,
thumbnails, 1080p copies and DB dumps.

- **The guard is Immich's per-user storage quota** (Administration > Users >
  edit > Quota size). Quota usage is the sum of a user's **original files**,
  plus uploads still in progress. Thumbnails and transcodes don't count, and
  they add roughly 10–20 % on top. So a quota of about **125 GiB** keeps the
  volume near 150 GB. Every account gets one, since Immich has no
  server-wide limit.
- **local-path doesn't enforce PVC sizes**, so the `moments-library`
  request is a label, not a limit.
- **Camera video is large.** A minute of 4K60 XAVC S-I at 600 Mbps is about
  4.5 GB, and iPhone ProRes is in the same range.

The volume shares avocado's `rpool` with every other PVC: a 342 GB
two-disk stripe. On 2026-12-23, 171 GB of it was used (50 %). The pool
alarms ([Monitoring](/platform/monitoring/)) are `ZFSPoolFillingUp` at 80 %
and `ZFSPoolCriticallyFull` at 90 %, so measured from that day:

| Moments on disk | Pool | |
|---|---|---|
| ~100 GB | 80 % | `ZFSPoolFillingUp` (warning) fires |
| ~137 GB | 90 % | `ZFSPoolCriticallyFull` fires |
| 150 GB | ~94 % | over both. ZFS slows down sharply this full |

In practice the warning at about 100 GB is the signal to add disk or free
space, before the budget is reached. Two things make deletes slow to help.
`rpool/var` snapshots keep deleted files for up to 3 months (the monthly
ones). And restic keeps them in its monthly snapshots on g8way for up to 6.

The off-box copy is capped at **150 GiB** on g8way, which matches the
budget: originals plus DB dumps stay under it while the quota holds. If they
ever pass it, backups fail on purpose and `BackupCronJobStale` fires.

## Backups

| Layer | What | Where | Survives |
|---|---|---|---|
| ZFS snapshots | everything | same pool | mistakes |
| Immich DB dump (02:00, keep 14) | the database | `/data/backups`, same pool | a broken database or migration |
| restic (03:30, `moments-backup`) | `/data` minus `thumbs/` and `encoded-video/`: originals, profile pictures, the DB dumps | g8way's own SSD, encrypted | losing avocado's stripe |

restic keeps 7 daily, 4 weekly and 6 monthly snapshots. A run that can't
reach g8way fails after 20 hours (`activeDeadlineSeconds`) instead of
hanging, and `BackupJobFailed` fires. A photo deleted in
Immich (30 days in its trash) stays restorable for up to six more months.
**`RESTIC_PASSWORD` in `secrets/moments.enc.yaml` is the encryption key**;
the admin key can recover it from git even with avocado gone.

```sh
just moments-backup-now                  # run tonight's backup now
just moments-restic snapshots            # what's in the repo
just moments-restic stats --mode raw-data
just moments-restic check                # repo integrity (metadata)
```

Restore outline (not yet rehearsed):

1. Scale `immich-server` to 0, then restore into the library volume:
   `restic restore latest --target /` from a Job that mounts
   `moments-library` read-write at `/data` with `moments-secret`'s RESTIC
   keys. This brings back `library/`, `upload/`, `profile/` and `backups/`.
2. If the database is lost too, start Immich against an empty database and
   pick **Restore from backup** on the welcome screen, using the newest dump
   in `/data/backups`.
3. Re-run the **thumbnail** and **transcode** jobs. `thumbs/` and
   `encoded-video/` were never backed up.

## Upgrading

Bump `immich-server` and `immich-machine-learning` together (new tag **and**
digest), after reading the release notes and taking a DB dump
(Administration > Job Queues > Create job > Create Database Dump). Postgres
major upgrades use upstream's `-upgrade` image on the same volume. The
Valkey and Postgres pins follow upstream's compose file for the release.

## Monitoring

- **Gatus**: `moments` (internal, `/api/server/ping` every 1m) and
  `moments.rithviknishad.dev` (public, plus TLS expiry).
- **Backups**: `BackupCronJobStale`, `BackupJobFailed` and
  `BackupCronJobMissing` cover `moments-backup` ([Monitoring](/platform/monitoring/#backups-backup-vmrulesyaml)).
- **NetworkPolicies**: default-deny ingress. The server's `:2283` is open to
  any source, since it's the front door with its own auth. A namespace rule
  can't describe its clients: on an agent (g8way, headless, mars), kube-proxy sends the
  LoadBalancer IP straight to the pod with the node's own address, and
  kube-router rejected that, so the browser showed "connection refused". Only
  the server reaches Postgres, Valkey and ML.
- **App gallery**: a **Moments** tile under Personal; [Pulse](/platform/pulse/)
  counts the namespace by name.
- Immich's Prometheus metrics (`IMMICH_TELEMETRY_INCLUDE`) are off for now.

## Files

| File | What |
|---|---|
| `k8s/moments/moments.yaml` | namespace, PVCs, the four Deployments, Services (`immich-server` is the LoadBalancer), Ingress |
| `k8s/moments/immich-config.yaml` | declared Immich settings (locked in the UI) |
| `k8s/moments/backup.yaml` | the nightly restic CronJob |
| `k8s/moments/networkpolicies.yaml` | ingress allow-list |
| `secrets/moments.enc.yaml` | `moments-secret`: `DB_PASSWORD`, `RESTIC_PASSWORD`, `RESTIC_REPOSITORY` |
| `k8s/restic/` | the backup target on g8way ([Storage](/platform/storage/#off-box-backups-restic-to-g8way)) |
