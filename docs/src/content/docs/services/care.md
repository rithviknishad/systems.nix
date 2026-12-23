---
title: "CARE — Open Healthcare Network HMIS + TeleICU"
description: "CARE is Open Healthcare Network's hospital management system. avocado runs the full stack — backend, frontend, object storage, the care-abdm plug (ABDM sandbox) — plus the 10bedicu TeleICU layer…"
sidebar:
  label: "CARE"
  order: 1
---

[CARE](https://github.com/ohcnetwork/care) is Open Healthcare Network's
hospital management system. avocado runs the full stack — backend, frontend,
object storage, the [care-abdm](https://github.com/ohcnetwork/care-abdm) plug
(ABDM sandbox) — plus the [10bedicu](https://github.com/10bedicu) TeleICU
layer (gateway middleware, device plugs, devices micro-frontend) and mock
devices to exercise it, across two namespaces: `care` (`k8s/care/`) and
`care-teleicu` (`k8s/care-teleicu/`).

A second, independent instance without TeleICU runs on the Raspberry Pi
**lumine** at `care-box.rithviknishad.dev`, on plain systemd instead of k8s:
see [CARE in a box](/services/care-box/).

Throwaway CARE instances (Playwright runs, branch and plug tests, demos) come
from [Mayfly](/mayfly/overview/): a fresh database cloned from a migrated + seeded
template, a public URL and an expiry, created over MCP or in its portal. The
two hand-built throwaway stacks at the end of this page predate it.

## Public hostnames

Flattened to a single label on purpose: Cloudflare's free Universal SSL cert
covers `*.rithviknishad.dev` but **not** `*.care.rithviknishad.dev`, so nested
subdomains would fail TLS at the edge.

| Hostname | Serves |
|---|---|
| `care.rithviknishad.dev` | **the app origin**, path-routed by Traefik (below) |
| `care-api.rithviknishad.dev` | Django API (gunicorn `:9000`) — kept for the TeleICU gateway's `CARE_API`, the JWKS trust, and Django admin |
| `care-teleicu-gateway.rithviknishad.dev` | TeleICU gateway (nginx `:8001`) |
| `care-teleicu-devices.rithviknishad.dev` | devices micro-frontend (module-federation remote) |
| `mock-ptz-camera.rithviknishad.dev` | mock PTZ camera 1's web UI (`:8080`, `admin`/`admin`); cameras 2–4 have no public host (see [Mock PTZ cameras](#mock-ptz-cameras)) |

### One origin, path-routed

`care.rithviknishad.dev` follows the layout of the
[care_create reference](https://github.com/ohcnetwork/care_create/tree/reference)
(which does it with an nginx gateway); here the `care` Ingress does it with
Traefik path rules, longest prefix first, paths forwarded **unmodified**:

| Path | Service | Why |
|---|---|---|
| `/api/*` | `care-backend:9000` | the SPA's API (`REACT_CARE_API_URL` = the origin itself) **and** ABDM callbacks (`/api/abdm/...`) |
| `/mfe-plugs/abdm/*` | `care-abdm-fe:80` | the ABDM MFE, built with `--base=/mfe-plugs/abdm/` (the plug's own SPA routes are `/abdm/...`, so its files can't live there) |
| `/care-uploads/*`, `/care-facility/*` | `versitygw:7070` | presigned uploads/downloads and facility cover URLs, path-style (`BUCKET_EXTERNAL_ENDPOINT` = the origin) |
| `/*` | `care-fe:80` | the SPA (nginx falls back to `index.html`) |

Same origin means no CORS for the SPA, the ABDM plug, or browser uploads, and
the SPA's CSP `'self'` already covers the buckets. SigV4 signs the `Host`
header, so presigned URLs work only because Traefik passes the original host
through to VersityGW. The old `care-s3.rithviknishad.dev` host is gone.
Adding another MFE plug = one more `/mfe-plugs/<slug>` path rule + image.

The CARE hosts are public by design — CARE brings its own auth. Uploads are
capped at ~100 MB by Cloudflare's free-plan request-body limit. The mock
camera is a synthetic test fixture with only baked-in `admin`/`admin` Basic
auth and, unlike the credential-relaying
[ONVIF console](/services/onvif-console/), is **not** behind Cloudflare Access — it holds nothing
sensitive and only ever serves a synthetic feed.

## Architecture

```mermaid
flowchart TB
    subgraph care[namespace: care]
        fe[care-fe nginx :80]
        abdmfe[care-abdm-fe nginx :80]
        api[care-backend gunicorn :9000]
        worker[celery worker]
        beat[celery beat - runs migrations]
        pg1[(postgres 17)]
        rds1[(redis 8)]
        s3[(VersityGW :7070)]
    end
    subgraph teleicu[namespace: care-teleicu]
        mw[teleicu-middleware daphne :8090]
        cel[teleicu-celery worker+beat]
        rtsp[stream-server RTSPtoWeb :8080]
        rp[reverse-proxy nginx :8001]
        mfe[teleicu-devices-fe nginx :80]
        cam["mock-ptz-camera ×4 :8080/:8554<br/>10.43.0.101–104"]
        vit[mock-vitals hl7]
        pg2[(postgres 17)]
        rds2[(redis 7.2)]
    end

    fe -.->|browser loads remote| abdmfe
    fe -.->|browser calls| api
    api --> pg1 & rds1 & s3
    worker & beat --> pg1 & rds1
    abdm[ABDM sandbox gateway] -->|callbacks /api/abdm| api
    worker -->|ABDM calls| abdm
    mw -->|Gateway_Bearer JWT| api
    mw --> pg2 & rds2
    mw -->|snapshots| s3
    cel --> pg2 & rds2
    rp --> mw & rtsp
    rtsp -->|verifyToken| mw
    rtsp -->|RTSP| cam
    mw -->|ONVIF| cam
    vit -->|POST /update_observations| mw
```

- **care backend** runs as three Deployments from one image: API
  (`start.sh` → gunicorn), celery worker, and celery beat —
  **beat runs DB migrations** on start, mirroring upstream's compose
  ordering. The API 500s harmlessly until first migrations finish.
- The API container's **requests/limits (500m/1Gi → 1 CPU/2Gi) and probe
  timings** (`/ping/`, delay 70s, timeout 20s, period 10s, 5 failures) are
  copied verbatim from the upstream **production** `care-be-api` deployment,
  so throttling- and probe-sensitive behaviour reproduces here rather than
  being masked by a more generous local budget. Don't "tune" them for this
  box — divergence defeats the point. The worker and beat are left
  unconstrained (this is a single-node box; only the API is being mirrored).
- **`collectstatic` runs on every API pod start** (it's in upstream's
  `start.sh`), because `STATIC_ROOT` is `/app/staticfiles` on the container's
  ephemeral filesystem — nothing persists it between restarts. With
  whitenoise's `CompressedManifestStaticFilesStorage` each start re-hashes and
  re-compresses (brotli + gzip) every static file. **This is the stack's most
  fragile moment.** Measured 2026-09-02 with the prod `cpu: 1` limit and the
  (since removed) `token_display` plug enabled: **collectstatic ~103s,
  container start → gunicorn listening ~114s** — against a liveness kill at
  120s. ~6s of headroom; one rollout's first container attempt genuinely lost
  that race and was killed mid-collectstatic. Enabling a plug that ships
  static assets directly lengthens this critical path (`token_display` alone:
  268 files copied / 1272 post-processed, vs 193 / 905 without it; `abdm`
  ships none — its UI is the separate MFE). The fix is a `startupProbe`; it's
  deliberately not applied so prod behaviour reproduces — see the comment in
  `k8s/care/care.yaml`.
- **TeleICU gateway** authenticates to CARE with JWTs signed by its own
  `JWKS_BASE64` key set; CARE fetches the public half from the gateway's
  OpenID endpoint. There is no shared secret between the two.
- **Browsers can call the gateway's API only from allowed origins.**
  `CORS_ALLOWED_ORIGINS` in the `teleicu-env` ConfigMap lists them:
  `https://care.rithviknishad.dev` (the SPA, where the devices MFE runs) and
  `http://care.localhost` (a local care_fe dev server). A page on any other
  origin still reaches the gateway, but the response carries no
  `Access-Control-Allow-Origin`, so the browser hides it and the device
  form's **Test connection** reports the gateway as unreachable. Check an
  origin with
  `curl -sI -H 'Origin: <origin>' https://care-teleicu-gateway.rithviknishad.dev/health/status | grep -i access-control`.
  `ALLOWED_HOSTS: "*"` is unrelated (it checks the `Host` header, wildcarded
  for probes and the in-cluster mocks), and the RTSPtoWeb stream paths send
  `Access-Control-Allow-Origin: *` regardless. A ConfigMap change needs
  `just care-teleicu-deploy` plus a restart of `teleicu-middleware` and
  `teleicu-celery`.
- The upstream gateway **nginx image hardcodes** its upstreams, so the
  Services must be named `teleicu-middleware` and `stream-server`.
- **RTSPtoWeb** verifies per-stream tokens against the middleware's
  `/verifyToken`; its full `config.json` (server block + camera streams) is
  **declarative** — seeded on every start from the `RTSPTOWEB_CONFIG_JSON` key
  of the sops `teleicu-secret` into an emptyDir (it writes stream state back, so
  a read-only mount would break it; the secret, not a plaintext ConfigMap,
  because each stream's RTSP URL embeds camera credentials). A pod/node restart
  therefore **restores all known cameras automatically**. Streams added ad-hoc
  via `just care-register-camera` still live only in the emptyDir (lost on
  restart) — persist a camera by adding it to the secret (see
  [Declarative camera streams](#declarative-camera-streams)).

## Custom images (built on the box, no registry)

Five images can't be consumed from upstream registries as-is:

| Image | Why custom |
|---|---|
| `care-backend:local` | plugins install at **build** time (`ADDITIONAL_PLUGS` → pip in the Dockerfile builder stage) — bakes in the plugs listed in `k8s/care/additional-plugs.json` (see [Plugs](#plugs)) |
| `care-fe:local` | the API URL (`REACT_CARE_API_URL` = the app origin) and the plug-overridable components (`REACT_MFE_REGISTERED_COMPONENTS=AddFacilitySheet`, care-abdm's) are compiled into the Vite bundle via `.env.local` |
| `care-abdm-fe:local` | the ABDM MFE, built from `k8s/care/abdm-fe/` (Dockerfile + nginx.conf adapted from care_create's reference) at the **same commit** the backend pins |
| `care-teleicu-devices-fe:local` | upstream publishes no image |
| `mock-ptz-camera:local` | upstream publishes no image (one image, all four [mock cameras](#mock-ptz-cameras)) |

The TeleICU gateway itself (middleware + celery, and its nginx reverse proxy)
is **not** built here: it tracks the gateway repo's `develop` branch through
the published `ghcr.io/10bedicu/teleicu_gateway{,_nginx}:latest` images
(upstream CI pushes `:latest` on every `develop` push), with
`imagePullPolicy: Always`, so `kubectl -n care-teleicu rollout restart
deploy/teleicu-middleware deploy/teleicu-celery` rolls to the newest build.

`just care-images` and `just care-teleicu-images` shallow-clone upstream into
the gitignored `.build/`, `docker build` (docker exists solely for this — see
[`docker.nix`](/platform/nix-modules/#dockernix--local-image-builds)), and pipe
`docker save` into `k3s ctr images import`. (`care-abdm-fe-image` needs no
clone: BuildKit's `ADD <git-url>#<sha>` fetches the pinned commit itself.)
Manifests use `imagePullPolicy: Never`, so a missed import fails loudly
(`ErrImageNeverPull`) instead of pulling something else. The `ADDITIONAL_PLUGS`
JSON must stay semantically identical between the build arg and the runtime
ConfigMap (build installs the packages; runtime adds them to
`INSTALLED_APPS`). The care_fe build needs ~4 GB RAM (Vite).

Each image has its own recipe — `care-backend-image <ref> [repo]`,
`care-fe-image <ref> [repo]`, `care-abdm-fe-image` — and `care-images` runs
all three. `care` and `care_fe` have **independent branches** (and may come
from forks), so each takes its own ref.

**Both repos track `develop`** (since 2026-11-27) — the recipes' defaults, so
an upgrade is a plain `just care-images` + restart. Currently deployed
(rebuilt 2026-12-14):

| Image | Source |
|---|---|
| backend | `ohcnetwork/care@develop` @ `1711ebe` + the care#3761 fix (below) |
| SPA | `ohcnetwork/care_fe@develop` @ `b079099` (includes [care_fe#17547](https://github.com/ohcnetwork/care_fe/pull/17547), merged 2026-12-04, which the SPA had run as a feature-branch build before this refresh) |
| ABDM MFE | `ohcnetwork/care-abdm@969a278` (from `additional-plugs.json`) |

**The care#3761 fix.** Upstream never imports the report models at app load
([care#3761](https://github.com/ohcnetwork/care/pull/3761) fixes that, still
open), and care-abdm's signals import `ReportUpload`, whose FK targets
`emr.Template` — so with the plug, Django's model check fails at start
(`emr.ReportUpload.template: (fields.E300) ... 'emr.Template' ... not
installed`) and all three backend pods crash-loop (beat included, so nothing
migrates). Verified still true on develop `1711ebe` (2026-12-14). Rather than a fork,
`care-backend-image` appends the PR's two imports (*last* in
`care/emr/models/__init__.py`) after cloning, guarded by a grep so it's a
no-op on any ref that already has them; delete that step once #3761 merges.
(Until 2026-11-27 this was a fork branch, `rithviknishad/care@rithviknishad/ENG-737-backup`,
carrying a cherry-pick.)

Pre-flight a new backend image before restarting anything — a throwaway pod
with the backend's env runs `check --tag models` (deterministic for E300;
plain `check` is import-order dependent) and `migrate --plan` (read-only):

```sh
kubectl -n care run care-preflight --rm -i --restart=Never \
  --image=care-backend:local --image-pull-policy=Never --overrides='{"spec":{
    "enableServiceLinks":false,"containers":[{"name":"care-preflight",
    "image":"care-backend:local","imagePullPolicy":"Never",
    "command":["sh","-c","python manage.py check --tag models && python manage.py migrate --plan"],
    "envFrom":[{"configMapRef":{"name":"care-backend-env"}},{"secretRef":{"name":"care-secret"}}]}]}}'
```

The 2026-11-27 switch to `develop` **could not migrate the DB forward**: the
ENG-737 line was never merged as such, so the old DB sat at `emr` 0094 with
14 migrations (0081–0094) develop doesn't have, while develop ends at its own,
different `emr` 0083/0084. So the DB was reset (`care-db-reset`) and rebuilt
from migrations + demo fixtures + the post-deploy wiring below. The images it
replaced are kept in k3s as `care-backend:pre-develop` / `care-fe:pre-develop`;
to roll back, on the box `k3s ctr images tag --force
docker.io/library/care-backend:pre-develop docker.io/library/care-backend:local`
(same for care-fe), then `just care-db-restore
pinned/care-pre-develop-20261127.dump` (it restarts the backend), restart
care-fe, and put the old `GATEWAY_DEVICE_ID`
(`4811afd7-3f7c-4689-997d-f0e3f92cf826`) back. The image tag must come first:
the restored DB needs the old code's migrations.

The **2026-12-04 refresh** to the latest `develop` (`ddfd840` → `cdc603d`,
SPA `5e02f9a` → `ef60eab`) would have migrated forward fine (pre-flight
planned only additive `emr` 0085–0089), but the DB was deliberately reset
and rebuilt from scratch anyway (migrations → `care-seed-demo` → plug
registrations → ABDM bridge → `care-wire-devices` on "FACILITY WITH
PATIENTS" → new `GATEWAY_DEVICE_ID`). The images it replaced are kept as
`care-backend:develop-20261127` / `care-fe:develop-20261127` /
`care-abdm-fe:develop-20261127`; rolling back is the same dance as above with
those tags, `pinned/care-pre-reset-20261204-080503.dump` and the old
`GATEWAY_DEVICE_ID` `9440e488-1576-48e5-8b73-7151db6999f3`.

The **2026-12-14 refresh** to the latest `develop` (`cdc603d` → `1711ebe`,
SPA `1739c9f` (care_fe#17547 feature branch) → `b079099`) migrated forward in place — pre-flight planned
only the additive `emr.0090_detectedissue_note`, applied by beat; no reset,
so devices, plug registrations and `GATEWAY_DEVICE_ID` carried over. care#3761
was still needed (the append applied). The ABDM MFE was rebuilt from the same
pinned commit. Rollback: tag `care-backend:pre-20261214` /
`care-fe:pre-20261214` / `care-abdm-fe:pre-20261214` back onto `:local`
(same `k3s ctr images tag --force` dance), `just care-db-restore
pinned/care-pre-20261214.dump`, then restart care-fe and care-abdm-fe.

Upgrading = re-run the image recipe and restart the affected Deployments:

```sh
just care-images                                         # all three at develop (the tracked branch)
just care-backend-image ENG-998                          # backend feature branch (default develop)
just care-backend-image my-branch rithviknishad/care     # backend from a fork
just care-fe-image my-branch                             # SPA only (default develop)
just care-abdm-fe-image                                  # ABDM MFE (sha from additional-plugs.json)
just care-images <be_ref> <fe_ref> [be_repo] [fe_repo]   # all three, other refs
kubectl -n care rollout restart deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
kubectl -n care rollout restart deploy/care-fe deploy/care-abdm-fe   # if rebuilt
```

The `:local` tag is shared, so a branch build overwrites whatever ref was built
last — roll back by rebuilding from `develop` and restarting again. A feature
branch whose migrations develop doesn't have leaves the DB unable to go back
to develop (see the 2026-11-27 switch above) — pin a dump first. Restart all
three backend Deployments together: they run the same image, and celery beat is
the one that applies migrations (see [Architecture](#architecture)).

## Deploying

```sh
just care-images <be_ref> <fe_ref>   # build + import backend, SPA, ABDM MFE
just care-teleicu-images    # build + import devices MFE + mock camera image (gateway: ghcr :latest)
just care-secrets           # create secrets/care.enc.yaml   (see k8s/care/secret.example.yaml)
just care-teleicu-secrets   # create secrets/care-teleicu.enc.yaml
just care-deploy            # namespace care: manifests + sops secret
just care-teleicu-deploy    # namespace care-teleicu: manifests + sops secret
just care-dns               # one-time: route the hostnames to the tunnel
just care-seed-demo         # demo fixtures (admin/admin + demo users) — OR createsuperuser
just care-register-mfe      # register the TeleICU devices MFE (plug_config API)
just care-register-abdm     # register the ABDM MFE (plug_config API)
just care-wire-devices <facility-uuid>   # TeleICU gateway/cameras/vitals devices (then set GATEWAY_DEVICE_ID)
```

Secrets follow the usual pattern: a full k8s `Secret` manifest lives
sops-encrypted in `secrets/*.enc.yaml` and is piped straight from `sops -d`
into `kubectl apply` — plaintext never touches disk. The `secret.example.yaml`
files document every key, including how to generate stable `JWKS_BASE64` key
sets (care and the gateway each need their **own**).

### Post-deploy wiring (one-time)

1. **Register the devices MFE** — done over the `plug_config` API, no UI
   clicks:

   ```sh
   just care-register-mfe            # admin/admin (from load_fixtures); pass
                                     # real creds on a hardened instance
   ```

   This upserts a `PlugConfig` (`POST`/`PUT /api/v1/plug_config/`, admin
   token) with slug `teleicu-devices` and
   `meta.url = https://care-teleicu-devices.rithviknishad.dev/assets/remoteEntry.js`.
   The SPA reads the (public) plug list on load and pulls the remote; the
   MFE's nginx already serves the required CORS headers. Verify with
   `curl -s https://care.rithviknishad.dev/api/v1/plug_config/`. Both
   registrations go through the generic `just care-register-plug <slug>
   '<meta-json>'`.
2. **Create the TeleICU devices** — one recipe, on any facility (demo:
   "FACILITY WITH PATIENTS"):

   ```sh
   just care-wire-devices <facility-uuid>          # admin/admin; pass real creds later
   ```

   It (re)creates the **gateway** device (`endpoint_address` = the gateway's
   public host), one **ONVIF camera per stream** in the sops
   `RTSPTOWEB_CONFIG_JSON` (the stream key becomes the device's `stream_id`,
   host + creds come from its RTSP URL, so the declarative streams below keep
   working unchanged), and the **mock HL7 monitor** vitals device
   (`endpoint_address` = one of the mock's `device_id`s, `192.168.1.13`).
   It also **places mock camera N on Ward A / Bed N** (N = 1–4, fixture
   locations) with a "Bed View" PTZ preset, so those beds' TeleICU views show
   a feed and a preset out of the box (skipped for a bed the facility
   doesn't have).
   Idempotent by `registered_name` (existing devices are PUT); secrets are
   never printed. It prints the gateway device ID. This is what a DB
   reset/restore needs afterwards — devices live in the CARE DB.

   > **Device metadata goes at the TOP LEVEL of the request body**, not in
   > `care_metadata`: the device plugs' `handle_create`/`handle_update` read
   > `request.data` directly and a `care_metadata` object is silently
   > ignored (you get a device with empty metadata). By hand, e.g.:
   > `POST /api/v1/facility/<id>/device/` with
   > `{"care_type":"gateway","status":"active","availability_status":"available","registered_name":"...","endpoint_address":"care-teleicu-gateway.rithviknishad.dev","insecure":false}`.
3. Put that ID into `GATEWAY_DEVICE_ID` in the `teleicu-env` ConfigMap
   (`k8s/care-teleicu/care-teleicu.yaml`), `just care-teleicu-deploy`, and
   restart the middleware (`kubectl -n care-teleicu rollout restart
   deploy/teleicu-middleware deploy/teleicu-celery`) — this also enables
   automated vitals observations. The middleware then signs JWTs with its
   JWKS and sends this ID as `X-Gateway-Id` on its CARE calls.
4. **Onboarding a NEW camera (ONVIF)** — the cameras already in the sops
   stream config are handled by step 2; this is for adding one. A camera
   device needs a **`stream_id`** —
   a stream registered in RTSPtoWeb — before it's useful, and the gateway
   doesn't derive that for you (its camera API only does PTZ/status; nothing
   syncs CARE cameras into RTSPtoWeb). So onboarding is:

   1. **Register the RTSP feed → get a stream_id.** ONVIF only exposes the
      RTSP URL (vendor-specific — never guess the path), so
      `just care-register-camera` asks the camera via ONVIF `GetStreamUri`
      from inside the middleware pod, then registers the feed (creds baked
      into the URL) with RTSPtoWeb and prints the id:

      ```sh
      # real camera: onvif_port 80 (default)
      just care-register-camera 192.168.1.50 admin 's3cr3t'
      # mock camera: its pinned ClusterIP, ONVIF on 8080
      just care-register-camera 10.43.0.102 admin admin 0 8080
      ```
   2. **Persist the stream** in the sops seed config — see
      [Declarative camera streams](#declarative-camera-streams) below.
   3. **Create the device**: `just care-wire-devices <facility-uuid>` picks
      up every persisted stream (or POST it by hand: `care_type: "camera"`,
      `type: "ONVIF"`, `gateway`, `endpoint_address`/`username`/`password`,
      `stream_id` — all top-level, see the note in step 2).

   The **Vitals observation device** for the mock HL7 monitor is also
   created by `care-wire-devices`. It only feeds CARE once it's attached to
   a patient **encounter**: the middleware's `automated_observations` task
   asks CARE for the gateway's monitors with `current_encounter` set and
   records their latest reading into that encounter. Until then the mock's
   `POST /update_observations` 200s land in the middleware only, and the
   task logs `Found 0 monitors` (which still proves the gateway → CARE JWT
   trust works: a broken trust is a 401, not an empty list).

   > **Gateway history (2026-12-04 → 12-14).** The gateway's `develop`
   > (= ghcr `:latest`) used to send each observation's `interpretation` as
   > a string (`"normal"`), but CARE's `ObservationSpec` has required a dict
   > since `emr` 0066 — so every hourly
   > `POST /api/vitals_observation_device/automated_observations/<id>/record/`
   > 500'd (the `care_teleicu_devices` plug lets the pydantic error escape),
   > and an unauthenticated request to the public gateway could move cameras
   > and mint stream tokens (DRF's default `AllowAny`). Until the fixes
   > merged, the middleware + celery ran a locally built image with the open
   > PRs merged in. On 2026-12-14 all three landed in `develop` (`a22ddee`)
   > and the Deployments went back to ghcr `:latest`:
   > - [#23](https://github.com/10bedicu/teleicu_gateway/pull/23) —
   >   `interpretation` as `{display, code (HL7 v3 N/L/H), highlight}`, the
   >   monitor's alarm limits as one `normal` reference range; S3 observation
   >   dump every 30 min (was 30 s), JSON body, Redis keys deleted only after
   >   upload.
   > - [#26](https://github.com/10bedicu/teleicu_gateway/pull/26) —
   >   `IsAuthenticated` by default; `Authorization: Care_Bearer <jwt>`
   >   (verified against CARE's `/api/gateway_device/jwks.json/`) required on
   >   every camera action, both `getToken` endpoints and `/devices/status`.
   >   CARE's `GatewayClient` already signs every gateway call that way, so
   >   the UI is unaffected; `update_observations` (mock vitals),
   >   `verifyToken` (stream server) and `health/*` stay public.
   > - [#25](https://github.com/10bedicu/teleicu_gateway/pull/25) — ONVIF
   >   requests time out (`CAMERA_REQUEST_TIMEOUT`, default 10 s) and move
   >   polling has a deadline (`CAMERA_MOVE_TIMEOUT`, default 30 s), answering
   >   504 instead of a hung sync worker that also stalls the health check.
   >
   > Known upstream wart: when a camera is unreachable the middleware logs
   > the whole camera request, **ONVIF password included**
   > (`onvif_zeep_camera_controller.py`), and Vector ships pod logs to
   > VictoriaLogs. Live vitals in the bed view (WebSocket from the gateway)
   > never depended on any of this.
   >
   > Testing it by hand: the middleware's `AppConfig.ready()` runs
   > `cache.clear()`, so **any** `manage.py` invocation in the middleware pod
   > wipes the Redis observation buffer first — sleep ~15 s before calling
   > the task, or it reports `No observations ... stored in redis`.
   WS-Discovery multicast doesn't cross the pod network, so onboarding is
   always by explicit address — which is how CARE does it anyway. (A
   ventilator mock Deployment also exists but is parked at `replicas: 0`: the
   current gateway image's observation schema rejects ventilator metrics like
   PEEP, so it can only crash-loop.)

   > **PTZ control hardcodes port 80.** CARE's `care_teleicu_devices` plug
   > (`camera_device/viewsets/actions.py::get_gateway_request_data`) sends
   > `{"hostname": endpoint_address, "port": 80, ...}` to the gateway for
   > *every* PTZ call (status/presets/gotoPreset/absoluteMove/relativeMove) —
   > it never reads a port from device metadata. Real ONVIF cameras answer on
   > 80 by default, so this is invisible for them, but the **mock** camera's
   > ONVIF/API server only listens on `:8080`. The fix lives in the k8s layer:
   > each [mock camera](#mock-ptz-cameras)'s Service has an `onvif-compat`
   > port aliasing Service `80 → containerPort 8080`, so the hardcoded port 80
   > still lands on the mock's real listener. If a future real camera's ONVIF is ever on a
   > non-80 port, it needs the same Service-level alias (or an upstream fix).

   > **An offline camera used to stall the whole gateway** (fixed by
   > teleicu_gateway#25, in `develop` since 2026-12-14). Each PTZ/status call
   > to an unreachable camera blocked in the middleware for ~25 s (the ONVIF
   > client is synchronous), and a few of them back to back starved its
   > probes (observed 2026-11-27, opening the then-offline CP Plus and
   > MATRIX): `teleicu-middleware` went unready, `reverse-proxy` (whose probe
   > goes through it) 502'd, Traefik answered `no available server` on the
   > gateway host, and `mock-vitals-hl7` crash-looped because it couldn't
   > POST — which is where most of that Deployment's restart count comes
   > from. Now such a call answers 504 after `CAMERA_REQUEST_TIMEOUT` (10 s)
   > and the probes stay green (verified 2026-12-14). Gatus'
   > `teleicu/cameras` group still shows which cameras are down. The
   > middleware's error log prints the camera's credentials on such failures
   > (upstream), so treat its logs as sensitive.

### Declarative camera streams

`just care-register-camera` writes a stream to RTSPtoWeb's API at **runtime**,
so it lives only in the pod's emptyDir — a stream-server or node restart drops
every such feed. To make a camera **survive restarts**, put its stream in the
seed config (`RTSPTOWEB_CONFIG_JSON` in the sops `teleicu-secret`), which the
stream-server re-seeds on every start:

```sh
# 1. Resolve the camera's RTSP URL (creds baked in) into a `streams` fragment.
#    stream_id MUST equal the CARE device's stream_id (read the device detail
#    API). onvif_port: 80 real, 8080 mock.
just care-resolve-camera 192.168.1.50 admin 's3cr3t' <stream-id>

# 2. Merge that fragment under "streams" in the secret's RTSPTOWEB_CONFIG_JSON.
just care-teleicu-secrets

# 3. Apply + roll the stream-server so it re-seeds.
just care-teleicu-deploy
kubectl -n care-teleicu rollout restart deploy/stream-server
```

The stream keys are stored **only in sops** (each channel URL embeds the
camera's `username:password`), never in a plaintext ConfigMap. Streams for
the seven cameras onboarded on avocado (the four
[mock cameras](#mock-ptz-cameras), MATRIX, PRAMA, CP Plus) are already baked
in, so they come back automatically after a reboot.

> **Every vendor's RTSP path differs** — the three physical cameras resolve to
> `/unicaststream/1` (MATRIX), `/Streaming/Channels/101` (PRAMA) and
> `/video/live?channel=1&…` (CP Plus). Never hand-write the path; always let
> `care-resolve-camera` ask the camera over ONVIF.

## Mock PTZ cameras

Four instances of the [mock-ptz-camera](https://github.com/10bedicu/mock-ptz-camera)
simulator (ONVIF PTZ + RTSP + a web UI with live preview, `admin`/`admin`)
stand in for a ward's worth of cameras, in
`k8s/care-teleicu/mock-ptz-cameras.yaml`. Each one has its own Service pinned
to a fixed ClusterIP, so it's addressed the way a real camera is: by IP.

| Camera | Service / Deployment | IP | Web UI | In CARE ("FACILITY WITH PATIENTS") |
|---|---|---|---|---|
| 1 | `mock-ptz-camera` | `10.43.0.101` | public: `mock-ptz-camera.rithviknishad.dev` | Mock PTZ Camera, Ward A / Bed 1 |
| 2 | `mock-ptz-camera-2` | `10.43.0.102` | in-cluster only | Mock PTZ Camera 2, Ward A / Bed 2 |
| 3 | `mock-ptz-camera-3` | `10.43.0.103` | in-cluster only | Mock PTZ Camera 3, Ward A / Bed 3 |
| 4 | `mock-ptz-camera-4` | `10.43.0.104` | in-cluster only | Mock PTZ Camera 4, Ward A / Bed 4 |

Each IP serves ONVIF and the web UI on `:8080` (and on `:80`, the
[port-80 alias](#post-deploy-wiring-one-time) CARE's PTZ calls need) and RTSP
on `:8554` (`rtsp://admin:admin@10.43.0.10N:8554/stream`). Each camera
advertises its own IP (`HOST_IP`) in its ONVIF responses and RTSP URLs, like a
real camera.

- **Why these IPs.** `10.43.0.0/24` is the static sub-range of k3s's default
  service CIDR (`10.43.0.0/16`): Kubernetes only allocates dynamic ClusterIPs
  there once the rest of the range is used up, so hand-picked addresses don't
  collide. Only `kubernetes` (`.1`) and `kube-dns` (`.10`) live there.
- **Reachable from inside the cluster only.** Every pod and node reaches them:
  the gateway, RTSPtoWeb, the [ONVIF console](/services/onvif-console/), a
  shell on avocado. Nothing advertises the service CIDR to the LAN or the
  tailnet, so a laptop can't. For cameras 2–4's web UI, port-forward:
  `kubectl -n care-teleicu port-forward svc/mock-ptz-camera-2 8080`, then
  `http://localhost:8080`.
- **`clusterIP` is immutable.** Changing a camera's IP means deleting its
  Service and re-applying (`kubectl -n care-teleicu delete svc <name>`, then
  `just care-teleicu-deploy`); `kubectl apply` alone fails with `may not change
  once set`.
- **One identity, four PTZ states.** All four render the same bundled 360°
  panorama and report the same ONVIF identity (serial `MOCK-PTZ-001`,
  hardcoded upstream), but each tracks its own pan/tilt/zoom and presets. The
  ONVIF console keys its run history by serial, so it files runs from all four
  under one camera.
- **Cost.** Rendering and encoding are on demand: an unwatched camera uses
  almost no CPU, and each watched one runs its own ffmpeg encoder
  (1280×720 at 30 fps).

### In CARE

All four are full CARE camera devices on the TeleICU gateway, each on its
own bed (table above) with a "Bed View" preset, so PTZ control and the live
feed work from the bed and device pages. Their streams are in the sops seed
like any other camera's, and `just care-wire-devices` re-creates the devices
and bed placements after a DB reset. Camera 1's device is the one onboarded
before the pin, so its `endpoint_address` is still the Service DNS name
(`mock-ptz-camera.care-teleicu.svc.cluster.local`), which resolves to
`10.43.0.101`.

### Adding another mock camera

1. Copy a camera's Deployment + Service in `mock-ptz-cameras.yaml` with the
   next number and IP (`mock-ptz-camera-5`, `10.43.0.105`: Service
   `clusterIP` and `HOST_IP`), add it to `MOCK_CAMERAS` in
   `k8s/care-teleicu/scripts/wire-devices.py` and to Gatus, then
   `just care-teleicu-deploy`.
2. Persist its stream: `just care-resolve-camera 10.43.0.105 admin admin '' 0 8080`
   (`''` mints a stream id), merge the fragment under `"streams"` via
   `just care-teleicu-secrets`, `just care-teleicu-deploy`, and
   `kubectl -n care-teleicu rollout restart deploy/stream-server`.
3. Create the device: `just care-wire-devices <facility-uuid>` (it places
   camera N on Ward A / Bed N if that bed exists).

## Plugs

Baked into `care-backend:local` at build time via `k8s/care/additional-plugs.json`
(kept in sync with the `ADDITIONAL_PLUGS` runtime ConfigMap value — the build
installs the pip packages, the runtime value adds them to `INSTALLED_APPS`):

| Plug | Source | Purpose |
|---|---|---|
| `gateway_device`, `camera_device`, `vitals_observation_device` | [10bedicu/care_teleicu_devices](https://github.com/10bedicu/care_teleicu_devices) | TeleICU gateway/camera/vitals devices (see above) |
| `abdm` | [ohcnetwork/care-abdm](https://github.com/ohcnetwork/care-abdm) `backend/` @ pinned sha | ABDM (India's digital health stack) HIP/HIU/NHPR integration; see [ABDM](#abdm-care-abdm-plug). Its frontend half is the `care-abdm-fe` MFE |

`token_display` ([ohcnetwork/care_token_display](https://github.com/ohcnetwork/care_token_display))
was dropped on 2026-09-29: it crashed the backend on the ENG-737 branch, and
its ~75 sound files were the biggest single cost in the collectstatic race
above.

The abdm entry pins a **commit** (`...care-abdm.git@<sha>#subdirectory=backend`)
because `care-abdm-fe-image` reads the same sha, which keeps the two halves of
the plug in lockstep. Bump the plug = edit the sha in **both**
`additional-plugs.json` and the `ADDITIONAL_PLUGS` ConfigMap value, rebuild the
backend + ABDM MFE, `just care-deploy`, and roll the Deployments; beat applies
any new `abdm` migrations.

Upgrading a plug's pinned ref = re-run `just care-images` and roll the
affected Deployments (see [Custom images](#custom-images-built-on-the-box-no-registry)).

Frontend-only plugs (no backend half: the dental chart, I/O balance and
pressure sore questionnaire groups) are hosted separately on
[careapps](/services/careapps/) and registered per CARE instance with
`just careapps-register <plug>`.

## ABDM (care-abdm plug)

[care-abdm](https://github.com/ohcnetwork/care-abdm) integrates CARE with
India's Ayushman Bharat Digital Mission, pointed at the **sandbox**. The
plug's own `docs/` (roadmap, dev setup, verification, ADRs) is the
authoritative reference; this section only covers how avocado wires it.

**Config.** Non-secret settings live in the `care-backend-env` ConfigMap (the
plug reads the `ABDM_` prefix); only the client credentials are in sops
(`ABDM_CLIENT_ID`/`ABDM_CLIENT_SECRET` in `secrets/care.enc.yaml`):

| Var | Value | Note |
|---|---|---|
| `ABDM_GATEWAY_URL` | `https://dev.abdm.gov.in` | no `/api/hiecm` suffix |
| `ABDM_HSP_URL` | `https://apihspsbx.abdm.gov.in` | HRP service registration + all M4 (NHPR) calls |
| `ABDM_ABHA_URL` | `https://abhasbx.abdm.gov.in/abha/api` | **no** `/v3` (the plug appends it) |
| `ABDM_CM_ID` | `sbx` | consent manager id |
| `ABDM_CALLBACK_BASE_URL` | `https://care.rithviknishad.dev` | bridge URL = this; callbacks land on `/api/abdm/...` |
| `ABDM_DEVELOPER_MODE` | `true` | sandbox only — see the warning below |

**Everything runs in celery.** Callback handlers, record staging, link
retries and the M3 chain are celery tasks, and the plug's periodic tasks
(`retry_share_items` every 5 min, `hiu_housekeeping` every 15 min) register
with the `care-celery-beat` Deployment. A dead worker shows up as "Celery
worker: blocker" in the developer readiness page.

### Activation (after a deploy on an empty DB)

1. `just care-register-abdm` — upserts plug_config `abdm` with
   `meta.url = https://care.rithviknishad.dev/mfe-plugs/abdm/assets/remoteEntry.js`,
   `name = care_abdm_fe` (the federation name). Reload the SPA; the ABDM
   screens and the overridden `AddFacilitySheet` appear.
2. Probes: `GET /api/abdm/health` (no auth, Gatus watches it) and, logged in,
   `GET /api/abdm/gateway/status` — proves the client id/secret get a gateway
   session.
3. **Register the bridge URL.** It is **one per client id**: registering
   avocado takes the sandbox client `SBXID_035123` over from any other
   environment (e.g. the laptop `care-abdm-sbx` cloudflared tunnel), which
   then stops receiving callbacks. Switching back = re-run the command there.

   ```sh
   just care-manage abdm_register_bridge_url --dry-run   # prints the URL + live bridge state
   just care-manage abdm_register_bridge_url
   ```

   A superuser can do the same from `/admin/abdm` in the SPA.
4. **Per facility:** link its HFR id (or create one with the M4 HFR wizard),
   then **"Register HRP service"** on the facility's ABDM setup page. The HIP
   id the registry issues (e.g. `IN1410000232_1`) is stored and sent as
   `X-HIP-ID`; a call sent with the bare HFR id is accepted (202) but its
   callback never arrives.

### Roadmap (milestones, as the plug defines them)

| Milestone | What | How to prove it here |
|---|---|---|
| Gateway session | client-credentials token | `/api/abdm/gateway/status` |
| **M1 Create** | ABHA enrolment / login (Aadhaar or mobile OTP) from the patient page | sandbox ABHA created and linked to a CARE patient |
| **M2 Attach** | HIP: discovery, care-context linking, consent, encrypted data push; Scan & Share | link init → OTP → confirm; a consent GRANTED → health-information pushed. Outside production the user-initiated link OTP is fixed at `123456` |
| **M3 Retrieve** | HIU: consent requests, receive pushed bundles at `/api/abdm/v3/hiu/health-information/transfer` (named in each request, no registration) | a record fetched from another sandbox facility |
| **M4 Enrol** | NHPR: HPR login ("My HPR ID" on the profile), HFR facility wizard | facility registered/linked in HFR from CARE |

Where each milestone actually stands is tracked in the plug's
`docs/03-roadmap.md`.

### Gotchas

- **Callbacks traverse Cloudflare.** ABDM's gateway POSTs to
  `https://care.rithviknishad.dev/api/abdm/...` through the tunnel. If the
  bridge shows the right URL but `/api/abdm/callbacks` (superuser) stays
  empty, check Cloudflare's security events. A bot/WAF challenge on a
  server-to-server POST fails silently; add a WAF skip rule for
  `/api/abdm/` if that's what is happening.
- **Developer mode is on and the demo users are public.** `ABDM_DEVELOPER_MODE=true`
  opens `/abdm/developer` and `/api/abdm/dev/*` (every exchange and plug
  table, values redacted) to **any logged-in user**, and the demo fixtures
  create users with a well-known password on a public host. Fine for a
  sandbox; turn it off (and rotate/disable demo users) before real data.
- **Sandbox credentials.** The client secret was shared in a chat to set this
  up; rotate it in the ABDM sandbox portal when convenient and update it with
  `just care-secrets` + a restart of the three backend Deployments.
- The plug **must not** be combined with the legacy `care_abdm` plug: both
  read `ABDM_*`.

## Object storage (VersityGW)

[VersityGW](https://www.versity.com/products/versitygw/) (`versity/versitygw`,
pinned) replaced MinIO on 2026-09-29. It's a stateless S3 gateway over a
plain POSIX directory: each bucket is a directory on the `versitygw-data` PVC
(50 Gi, **`local-path-retain`**), each object an ordinary file, S3 metadata
(Content-Type, ETag, ...) in `user.*` xattrs — which works because rpool has
`xattr=sa`. So objects are inspectable, and back-up-able, with plain file
tools on the host.

The `versitygw-buckets` Job (aws-cli) idempotently creates three buckets:
`care-uploads` (patient files, private: presigned URLs only),
`care-facility` (facility covers + profile pictures, **anonymous
`s3:GetObject`** bucket policy because CARE hands out plain unsigned URLs for
these; listing stays denied), and `teleicu-gateway` (camera snapshots, shared
with `k8s/care-teleicu`).

CARE talks to it in-cluster (`BUCKET_ENDPOINT=http://versitygw:7070`) but
generates URLs against `BUCKET_EXTERNAL_ENDPOINT=https://care.rithviknishad.dev`,
whose `/care-uploads` and `/care-facility` paths route to VersityGW (see
[One origin](#one-origin-path-routed)). `BUCKET_PROVIDER` stays `MINIO`:
to CARE that just means "generic path-style S3 at `BUCKET_ENDPOINT`".

**Region is `ap-south-1`, not `us-east-1`, on purpose.** For regions that
still allow legacy SigV2 (us-east-1 does), botocore presigns S3 URLs with
SigV2 (`AWSAccessKeyId`/`Signature`). MinIO accepted that; VersityGW rejects
it (`400 ... Please use AWS4-HMAC-SHA256`), which breaks every browser upload
and download. A SigV4-only region makes botocore emit `X-Amz-*` SigV4 URLs.
The region must match everywhere, since the gateway checks the credential
scope: `BUCKET_REGION` (care ConfigMap), `VGW_REGION` (VersityGW),
`AWS_DEFAULT_REGION` in the bucket Job and in the TeleICU ConfigMap (its
middleware's boto3 client sets no region).

Credentials: VersityGW's root access key/secret **are** `BUCKET_KEY`/
`BUCKET_SECRET` from the care secret (via `secretKeyRef`, so the gateway
sees nothing else), and the TeleICU secret's `S3_ACCESS_KEY_ID`/
`S3_SECRET_ACCESS_KEY` carry the same pair. A dedicated IAM account would add
ceremony, not security, on a single-admin box. Validated after the switch
(CARE's own client config, through Cloudflare): presigned PUT/GET 200 on both
buckets, anonymous GET 403 on `care-uploads` / 200 on `care-facility`,
anonymous LIST 403 on both.

## Backups

Nightly `pg_dump` CronJobs (`care-db-backup` 02:30, `teleicu-db-backup`
02:45) write compressed custom-format dumps to dedicated PVCs, pruned after
14 days. This is an **app-level** safety net (bad migration, accidental
delete). Uploaded files are **not** in these dumps — they're VersityGW files
on their own retained PVC (covered by ZFS snapshots only).

Check at any time whether a restorable backup actually exists:

```sh
just backups-status   # PVs + reclaim policies, last CronJob success, dumps on disk
```

### Pinned dumps, reset, restore

Ad-hoc dumps go to `pinned/` on the same `care-db-backups` PVC. The nightly
prune only touches the PVC's top level (`find -maxdepth 1`; before
2026-09-29 it recursed and would have eaten pinned dumps after 14 days), so
pinned dumps stay until deleted by hand.

```sh
just care-db-pin before-upgrade        # -> pinned/care-before-upgrade.dump (+ TOC count, sha256)
just care-db-reset                     # [confirm] pin, DROP+CREATE the DB, FLUSHALL redis,
                                       # restart backend; beat re-migrates from scratch
just care-seed-demo                    # then: demo fixtures on the empty DB
just care-register-abdm && just care-register-mfe      # plug_configs live in the DB too
just care-manage abdm_register_bridge_url              # re-assert ABDM bridge (idempotent)
just care-wire-devices <facility-uuid>                 # TeleICU devices; new GATEWAY_DEVICE_ID
just care-db-restore pinned/care-pre-abdm-reset-2026-09-29.dump   # [confirm] pin, then restore
```

> **Login is rate-limited to 5 per 10 min per username** (`RATE_LIMIT`,
> default `5/10m`; failures count too). `care-register-abdm`,
> `care-register-mfe` and `care-wire-devices` each log in as admin, so the
> rebuild sequence above uses 3 of the 5 — a couple of manual API checks on
> top and admin logins answer `429 Too Many Requests Provide Captcha` until
> the window rolls over.

Both destructive recipes pin the current state first, so each is undoable
with `care-db-restore`. Restore works for a dump **older** than the running
code (beat migrates it forward on start). A dump that needs migrations the
image doesn't have needs the matching image first. The TeleICU DB is
untouched by either, but CARE-side devices, plug_configs and users go with
the CARE DB: after a reset re-run the steps above and update
`GATEWAY_DEVICE_ID` (see [Post-deploy wiring](#post-deploy-wiring-one-time)).

To just *look* at an old dump without touching the live DB, `pg_restore` it
into a scratch database on the same Postgres (`createdb care_old`, restore
with `DATABASE_URL`'s db swapped to `care_old`, `dropdb care_old` when done).

| Pinned dump | What |
|---|---|
| `pinned/care-pre-abdm-reset-2026-09-29.dump` | the DB before the ABDM/ENG-737 reset (develop-era schema; demo fixtures + users, **no** TeleICU gateway/camera devices — those predate every retained dump). sha256 `ea1aa8c4ad085633b8effc0fb55a41a7008e028d2790bf73938352b45fbf2148`, 1680 TOC entries; test-restored into a scratch DB cleanly |
| `pinned/care-pre-reset-20260929-141606.dump` | same state, taken automatically by `care-db-reset` (sha256 `e8f4e12d…696bd`) |
| `pinned/care-pre-ENG-737-backup-20261013.dump` | the DB on the ENG-737-test-fixtures fork backend, before the switch to `ENG-737-backup` (sha256 `680b9083…3cb41`, 2152 TOC entries) |
| `pinned/care-pre-ENG-737-backup-rollout-20261013.dump` | same, re-pinned right before the rollout applied `emr` 0089–0094 (sha256 `6208df3f…63edd`, 2152 TOC entries) |
| `pinned/care-pre-develop-20261127.dump` | the last ENG-737-backup-era DB (`emr` 0094; "OHC Hospital" + TeleICU devices, mock camera on Ward A / Bed 3), before the reset onto `develop` — the one to restore when rolling back (needs the `:pre-develop` images, see [Custom images](#custom-images-built-on-the-box-no-registry)). sha256 `3b3d3f7a…159d8`, 2282 TOC entries |
| `pinned/care-pre-reset-20261127-111302.dump` | same state, taken automatically by `care-db-reset` (sha256 `1c2eb11f…06047`) |
| `pinned/care-pre-reset-20261204-080503.dump` | the develop `ddfd840` DB (`emr` 0084; demo fixtures + TeleICU devices from the 2026-11-27 rebuild), taken by `care-db-reset` before the 2026-12-04 rebuild on develop `cdc603d` — restore with the `:develop-20261127` images. sha256 `0af43853…f1fa78e29c8df`, 2371 TOC entries |

### The backup PVC must outlive its namespace

The `care-db-backups` PVC uses the **`local-path-retain`** StorageClass
(`reclaimPolicy: Retain`), not the default `local-path` (`Delete`).

This is not a detail. On **2026-08-31** the `care` namespace was deleted to
clean up a runaway scale-up. Deleting a namespace deletes its PVCs, and under
`Delete` that destroys the backing volume and its data directory — so the
CARE database **and all 14 days of its backups went at the same moment**,
because the backups lived in the namespace they were protecting. There was
nothing to restore from. See [Storage](/platform/storage/).

`storageClassName` is immutable on an existing PVC, so a backup volume that
predates this change cannot simply be moved onto the new class. Patch the live
PV's reclaim policy instead — same protection, no data movement:

```sh
just backups-protect   # idempotent; patches *-db-backups PVs to Retain
```

> **Still not disaster recovery.** The backup PVCs, the databases, and the
> VersityGW objects all live on the same striped, non-redundant rpool
> ([Storage](/platform/storage/)). Retain protects against an *operator mistake*, not
> against a disk failure — losing either disk still loses all of it.
>
> The layers today, weakest to strongest:
> 1. **ZFS snapshots** of `rpool/var` — block-level undo, same pool.
> 2. **These `pg_dump`s** on `local-path-retain` — portable, survive the namespace.
> 3. **An offsite copy** (restic/rclone to B2/R2, or `zfs send` to another
>    box) — **still not wired**. This is the only layer that survives losing a
>    disk, and it remains the biggest open gap.

## Monitoring

Gatus probes everything under the **`ohcnetwork/care-avocado`** group on
[status.rithviknishad.dev](https://status.rithviknishad.dev): the public
edges (`care-api /ping/`, the SPA, the gateway root, the MFE's
`/health`, all with TLS-expiry checks; `care-abdm` = `/api/abdm/health` on the
app origin, which also proves the `/api` path route and that the plug loaded;
`care-abdm-fe` = the ABDM MFE's `remoteEntry.js`) and the in-cluster
components (VersityGW `/health`, middleware, RTSPtoWeb). Cameras live in their own
**`ohcnetwork/teleicu/cameras`** subgroup (mock + physical), kept separate so
camera flakiness doesn't dilute the main rollup. The four mock cameras are
probed at their pinned IPs on port 80 (`http://10.43.0.101/` … `104`), the
address and port CARE's PTZ calls use, and camera 1 also at its public edge
`mock-ptz-camera.rithviknishad.dev` (+ TLS-expiry); physical ONVIF cameras are
probed with a raw **TCP connect to their RTSP port (554)**, since a
power/network drop is the failure that matters and the on-demand token-gated
video pipeline isn't probeable without a live viewer; add one line per camera
you onboard. The mock vitals devices are outbound-only and unprobeable; their
failure shows up as stale observations. Alerts go to the usual
`avocado-alerts` ntfy topic ([Monitoring](/platform/monitoring/)).

## Throwaway: care-plugs-test

:::note
New throwaway stacks should be [Mayfly](/mayfly/overview/) instances instead of
hand-built namespaces like this one and care-passkey below.
:::

A **temporary**, minimal CARE in `k8s/care-plugs-test/` (namespace
`care-plugs-test`) for testing relative plug URLs in care_fe
([ohcnetwork/care_fe#17184](https://github.com/ohcnetwork/care_fe/pull/17184))
with the [care_flappy_filly](https://github.com/rithviknishad/care_flappy_filly) MFE.
Public at `https://care-plugs-relative-remote-entry.rithviknishad.dev`, one
origin with **nothing absolute baked in**:

| Path | Backend |
|---|---|
| `/api/*` | `care-backend` (stock `ghcr.io/ohcnetwork/care:latest`) |
| `/plugs/care_flappy_filly/*` | `care-flappy-filly-fe` (built with `--base=/plugs/care_flappy_filly/`) |
| `/*` | `care-fe` built from the PR branch with an **empty** `REACT_CARE_API_URL` |

The plug is registered with a **relative** `meta.url`
(`/plugs/care_flappy_filly/assets/remoteEntry.js`) plus
`localPath: /plugs/care_flappy_filly` for its translations.

```sh
just care-plugs-test-images [fe_ref] [fe_repo] [plug_ref]   # build + import into k3s
just care-plugs-test-deploy     # manifests + random in-cluster Secret
just care-plugs-test-seed       # load_fixtures + register the plug (once, empty DB)
just care-plugs-test-register   # (re)register the plug (relative url)
just care-plugs-test-status
```

Deliberately cut corners (it's disposable): no object storage (uploads
fail; flappy filly only keeps its high score in user preferences), no backups,
no stable JWKS (a backend restart logs everyone out), DB on `local-path`
(dies with the namespace), the Secret is generated in-cluster rather than
sops-managed, demo creds (`admin`/`admin`, `care-doctor`/`Ohcn@123`), and no
Gatus probe or gallery tile. **Remove when done:** `just
care-plugs-test-destroy`, drop its host from `modules/cloudflared.nix` (+ `just
deploy`), delete the CNAME in Cloudflare, and delete `k8s/care-plugs-test/`,
its recipes and this section.

## Throwaway: care-passkey

A **temporary**, minimal CARE 3.1 in `k8s/care-passkey/` (namespace
`care-passkey`) for testing passkey (WebAuthn) sign-in. Public at
`https://care-passkey.rithviknishad.dev`, one origin:

| Path | Backend |
|---|---|
| `/api/*` | `care-backend`: care `develop` + the [care_passkeys](https://github.com/jesbinjoseph/care_passkeys) backend plug (its API is `/api/care_passkeys/*`) |
| `/plugs/care_passkeys_fe/*` | `care-passkeys-fe`: the [care_passkeys_fe](https://github.com/jesbinjoseph/care_passkeys_fe) MFE, built with `--base=/plugs/care_passkeys_fe/` |
| `/*` | `care-fe`: stock care_fe `develop`, built with `REACT_MFE_REGISTERED_COMPONENTS=Login` |

The plug overrides `Login` (the stock page plus a **Sign in with a passkey**
button portalled in right after the staff form) and fills the
`UserProfileSections` slot (a **Passkeys** card on your own profile to
add/rename/remove them). The override only applies if `Login` was listed in
`REACT_MFE_REGISTERED_COMPONENTS` when care_fe was **built**; otherwise the
login page silently stays stock. It used to override `StaffLoginForm`, but
that exists only on `develop` and an unknown name fails the care_fe build on
`3.1/base`, so since 2026-12-08 (care_passkeys_fe `0c81b49`) it is `Login`,
which both have — a care_fe still built with `StaffLoginForm` shows no
button. Its plug_config row (`just
care-passkey-register`) uses an absolute `meta.url`
(`https://care-passkey.rithviknishad.dev/plugs/care_passkeys_fe/assets/remoteEntry.js`);
`localPath: /plugs/care_passkeys_fe` serves its `locale/en.json` (without it,
care_fe fetches from the *origin* of `meta.url`, dropping the path — here
care_fe's own file). Since `68c1fc5` the plug also bundles its English
strings into care_fe's i18next as a fallback for hosts without `localPath`.

History: the plugs first targeted care 3.0, with care_fe from
[jesbinjoseph/care_fe@feat/passkey-login-slot](https://github.com/jesbinjoseph/care_fe/tree/feat/passkey-login-slot)
for a `LoginActions` slot. On 2026-12-08 both were rebuilt for 3.1 and no
longer need the fork, so this stack moved to `develop` (its DB was migrated
forward from 3.0).

As in k8s/care, the ConfigMap must also carry `ADDITIONAL_PLUGS`: upstream's
`prod.Dockerfile` only sets it in the builder stage, so without the runtime
copy the plug is pip-installed but never added to `INSTALLED_APPS` (no
`/api/care_passkeys`, no migrations). The backend plug is configured via env
in the ConfigMap rather than `configs` in that JSON, so the image is
host-agnostic:
`PASSKEY_RP_ID=care-passkey.rithviknishad.dev` and
`PASSKEY_ALLOWED_ORIGINS=https://care-passkey.rithviknishad.dev`. Both are
required — the plug's system checks fail `migrate` (and so celery-beat)
without them. Passkeys are bound to the RP ID: **renaming the host breaks
every registered passkey**. WebAuthn needs HTTPS, which Cloudflare provides.

```sh
just care-passkey-images        # all three images (or one of the below)
just care-passkey-backend-image [ref] [repo] [plug_ref] [plug_repo]   # care develop + care_passkeys
just care-passkey-fe-image [ref] [repo]                               # care_fe develop
just care-passkey-plug-fe-image [ref]                                 # the MFE
just care-passkey-restart       # roll pods onto rebuilt :local images
just care-passkey-deploy        # manifests + random in-cluster Secret
just care-passkey-seed          # load_fixtures + register the plug (once, empty DB)
just care-passkey-register      # (re)register the plug
just care-passkey-status
```

`care-passkey-backend-image` resolves `plug_ref` to a commit SHA before
building: a literal `@main` in the `ADDITIONAL_PLUGS` build-arg never
changes, so Docker would keep the cached install layer and silently ship the
old plug. The plug pins `webauthn==2.8.0` and `pyOpenSSL<26.3`, which fit
care 3.1's `cryptography==48.0.1` pin (webauthn 3.x and pyOpenSSL 26.3+ need
`cryptography>=49`, which pip would otherwise upgrade to).

To try it: sign in as `care-doctor`/`Ohcn@123`, open your own profile, add a
passkey (asks for your password again), sign out, then use **Sign in with a
passkey** on the login page.

Same cut corners as care-plugs-test: no object storage (uploads fail), no
backups, no stable JWKS (a backend restart logs everyone out), DB on
`local-path` (dies with the namespace), Secret generated in-cluster rather
than sops-managed, demo creds (`admin`/`admin`, `care-doctor`/`Ohcn@123`),
and no Gatus probe or gallery tile. **Remove when done:** `just
care-passkey-destroy`, drop its host from `modules/cloudflared.nix` (+ `just
deploy`), delete the CNAME in Cloudflare, and delete `k8s/care-passkey/`, its
recipes and this section.
