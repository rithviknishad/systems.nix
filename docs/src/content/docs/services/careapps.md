---
title: "careapps: public host for frontend-only CARE plugs"
description: "https://careapps.rithviknishad.dev serves frontend-only CARE plugs (module-federation remotes with no backend half) as static files, one path per plug:"
sidebar:
  label: "Care apps"
  order: 3
---

`https://careapps.rithviknishad.dev` serves **frontend-only CARE plugs**
(module-federation remotes with no backend half) as static files, one path
per plug:

```
https://careapps.rithviknishad.dev/plugs/<federation name>/assets/remoteEntry.js
```

Any CARE deployment can load them cross-origin by registering that URL in its
`plug_config`: avocado's [CARE](/services/care/), [care-box](/services/care-box/), or a
laptop dev stack. It runs on k3s under `k8s/careapps/`.

```mermaid
flowchart LR
    browser[Browser on a CARE page<br/>care.rithviknishad.dev, care-box, ...] -->|plug_config url<br/>import remoteEntry.js| cf[Cloudflare edge + tunnel]
    browser -->|localPath/locale/lng.json| cf
    cf --> traefik[Traefik :80<br/>host careapps, path /plugs]
    traefik --> svc[Service careapps-plugs]
    svc --> pod[nginx: one pod<br/>image careapps-plugs:local]
    gatus[Gatus] -->|each remoteEntry.js| cf
```

| | |
|---|---|
| Host | public `https://careapps.rithviknishad.dev`, only `/plugs/*` is routed (everything else is Traefik's 404). No auth: it serves open-source build output only. |
| Image | `careapps-plugs:local`, built on the box from `k8s/careapps/plugs/` and imported into k3s (no registry) |
| Data / secrets | none |
| Monitoring | Gatus group `ohcnetwork/careapps`, one probe per plug ([Monitoring](/platform/monitoring/)) |
| [Apps page](/services/apps/) | not a star, on purpose: there is no page to browse, only module entry points |

## Plugs

| Plug (slug = federation name) | Source | Branch | What it adds to CARE |
|---|---|---|---|
| `care_dental_fe` | [rithviknishad/care_dental_fe](https://github.com/rithviknishad/care_dental_fe) | `care-3.1` | "Dental chart" questionnaire group (odontogram) |
| `care_io_balance_fe` | [rithviknishad/care_io_balance_fe](https://github.com/rithviknishad/care_io_balance_fe) | `care-3.1` | "Intake / output balance" questionnaire group + I/O Balance encounter tab |
| `care_pressure_sore_fe` | [rithviknishad/care_pressure_sore_fe](https://github.com/rithviknishad/care_pressure_sore_fe) | `care-3.1` | "Pressure sore chart" questionnaire group (body maps) |

The `care-3.1` branches follow CARE's compatibility-branch model: they need
**CARE 3.1 or later** on the loading instance. The image is built from each
branch's head **at build time**. A new commit on a branch is not served
until the next `just careapps-image` + `just careapps-restart`. The build
prints the resolved SHAs and stamps them on the image as labels
(`dev.rithviknishad.careapps.<plug>`).

## Registering a plug on a CARE instance

```sh
just careapps-register care_dental_fe                      # avocado's CARE, admin/admin
just careapps-register care_dental_fe https://care-box.rithviknishad.dev myadmin 's3cr3t'
```

This upserts a `plug_config` row (slug = federation name) with:

```json
{
  "url": "https://careapps.rithviknishad.dev/plugs/care_dental_fe/assets/remoteEntry.js",
  "localPath": "https://careapps.rithviknishad.dev/plugs/care_dental_fe",
  "name": "care_dental_fe"
}
```

**`localPath` must be the full plug URL.** care_fe loads a plug's
translations from `<localPath>/locale/<lng>.json`. Without `localPath` it
falls back to the bare **origin** of `url`, i.e.
`https://careapps.rithviknishad.dev/locale/…`. That 404s because every plug
lives under its own sub-path. (`localPath` is only used for translations, so
an absolute URL is safe.) English strings are compiled into the plugs, so the
symptom of a wrong `localPath` is missing non-English translations, not a
broken plug.

## How it is served

- **One image, one build stage per plug.** `plugs/Dockerfile` builds every
  plug in parallel and copies each `dist/` to
  `/usr/share/nginx/html/plugs/<name>/`. BuildKit caches each stage on its
  commit, so a rebuild only recompiles plugs whose branch moved.
- **The plugs' own `npm run build`, no `--base`.** Their output is fully
  relative to `remoteEntry.js`: chunks import `./x.js`, and the federation
  CSS injector resolves the stylesheet against `import.meta.url`. That
  works under any mount path and from any host origin. An absolute
  `--base=/plugs/<name>/` (what [Mayfly's image variants](/mayfly/templates/#image-variants-care-with-plugs)
  use) also works, but it has to track the path the plug is served at.
- **`npm run guard` gates the build.** It checks that no chunk bundles its own
  React and that every CSS rule is scoped to the plug. A plug that would break
  the host page fails the image build instead of shipping.
- **CORS `*` on every response.** A dynamic `import()` of a cross-origin
  module and the locale `fetch` are both CORS requests. A wildcard is fine:
  the files are public and no request carries credentials. nginx gotcha:
  `add_header` in a `location` replaces the inherited headers, so
  `plugs/nginx.conf` repeats the CORS header in each location.
- **Caching.** `remoteEntry.js` and `locale/*` have stable names, so browsers
  must revalidate them (ETag → cheap 304). `remoteEntry.js` is sent
  `private, no-cache`, not a bare `no-cache`. `.js` is a cacheable extension
  at Cloudflare, and the zone's **Browser Cache TTL (4h) rewrites** a bare
  `no-cache` to `max-age=14400`. Browsers would then keep a stale entry for
  hours after a rebuild, pointing at hashed chunks the new image no longer
  has, so the plug fails to load. `private` makes the edge `BYPASS` and pass
  the header through. `locale/*.json` doesn't need it because Cloudflare
  doesn't cache JSON by default. Everything else under `assets/` is
  content-hashed and sent `immutable` for a year.
- **JS MIME type.** `.js`/`.mjs` are forced to `text/javascript`; browsers
  refuse module scripts with any other type.

## Operating

```sh
just careapps-image            # build all plugs (care-3.1 heads) + import into k3s
just careapps-deploy           # kubectl apply -k k8s/careapps
just careapps-restart          # roll the pod onto a freshly imported image
just careapps-status
```

Update to the latest branch heads: `just careapps-image && just careapps-restart`.
To build different refs (a branch, tag or SHA for each plug):
`just careapps-image <dental_ref> <io_balance_ref> <pressure_sore_ref>`.

First-time setup (already done):

```sh
cloudflared tunnel route dns avocado careapps.rithviknishad.dev
just deploy                    # adds the host to modules/cloudflared.nix's tunnel ingress
just careapps-image && just careapps-deploy
kubectl apply -k k8s/monitoring   # Gatus probes
```

### Adding a plug

Only frontend-only plugs belong here. A plug with a backend half must be
installed into that CARE instance's backend image. Its MFE is better served
from that instance's own origin (see `/mfe-plugs/abdm` on [CARE](/services/care/#plugs)),
so the two halves stay pinned to the same commit.

1. Add a build stage + `COPY --from` + `ARG`/`LABEL` line to
   `k8s/careapps/plugs/Dockerfile`, and a ref parameter to
   `careapps-image` in the `justfile`.
2. Add a Gatus probe for its `remoteEntry.js` (group `ohcnetwork/careapps`)
   and bump `checksum/config`.
3. Add it to the table above. Then rebuild, restart, and
   `just careapps-register <name>` on each CARE instance that should load it.

### Removing

Unregister the plug from every CARE instance first; otherwise those
instances log a failed remote load on every page view. Then delete its
Dockerfile stage, recipe parameter, Gatus probe and table row, and rebuild.
To retire careapps entirely, delete the `careapps` namespace (confirm first),
the tunnel host in `modules/cloudflared.nix` + its DNS route, the
`ohcnetwork/careapps` Gatus group, the `careapps-*` recipes and this page.
