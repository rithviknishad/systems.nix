---
title: "Apps: the `/apps/` page"
description: "Every public app on one page: a sky of constellations over the machines that run them, lit by live probe results. How it's built and how to add an app."
sidebar:
  label: "Apps"
  order: 4
---

[`{{brand.site}}/apps/`](/apps/) lists every app with a public address. Each app
is a star, each group a constellation, and the five machines stand on the
horizon below. It's a page of [this site](/start/this-site/), so it's hosted on
Cloudflare and opens even when avocado is down.

## What it shows

| | |
|---|---|
| A lit star | the app's last Gatus check passed. The time is how long the check took, from the cluster |
| A red, dashed star | the last check failed. It also says "not answering", so it doesn't rest on colour |
| A grey star | no result yet |
| Dots circling Mayfly | one for each live instance |
| A ring over every star | fresh results just arrived |
| The machines | up or down, CPU, memory, temperature, uptime, and "disk failing" when SMART says so |
| Light beams | point at a machine to see what it runs, or at a star to see where it runs |

Everything live comes from [Pulse](/platform/pulse/), polled every 15 seconds. If
it can't be reached, the page shows the snapshot from the last build, says so,
and changes "Answering" to "Answered at the last check".

**Getting around:** `/` or `Ctrl`/`Cmd`+`K` searches names, purposes and machines;
the arrow keys step through matches, `Enter` opens one and `Esc` steps back out. A
constellation's name flies to it. On a phone the first tap flies in and the second
opens the app.

## Adding or removing an app

Add one entry to `apps` in `docs/src/data/apps.mjs`:

```js
{ id: "myapp", group: "toolbox", at: [0.1, 0.5], side: "b", name: "My App", icon: "box", on: "mars",
  gate: own, what: "What it's for, in one sentence.", words: "extra search words",
  url: at("myapp"), doc: "/services/myapp/", probe: `public/myapp.${d}` },
```

- **`at`** is its place in the constellation, about -1 to 1 with y pointing down,
  and **`side`** is where its name goes (`t`, `r`, `b`, `l`). Join it to a
  neighbour in the group's `lines`.
- **`on`** is the machine it runs on. Change it when a workload moves.
- **`probe`** is the Gatus endpoint, `group/name`.
- **`icon`** is a name from `docs/src/components/site/Icon.astro`.

The landing page's service cards read the same entries, so the words are
written once.

:::note[The build catches a forgotten app]
`docs/scripts/gen.mjs` reads every public `Ingress` under `k8s/` and fails the
build if a host isn't on the page, or if a `probe` isn't in Gatus. A host that
isn't an app (an API, files another app loads) goes in `notApps` with its reason.
:::

## How it's drawn

| File | What |
|---|---|
| `docs/src/data/apps.mjs` | the apps, the constellations' shapes, and what isn't listed |
| `docs/src/pages/apps.astro` | the page: the sky, then the same apps as a list |
| `docs/src/components/site/Sky.astro` | the hero's markup and styles |
| `docs/src/scripts/apps.ts` | live data, search, selection, the readout |
| `docs/src/scripts/sky.ts` | the camera, stars, lines and beams (a 2D canvas) |
| `docs/src/scripts/nebula.ts` | the gas and the planet's edge (one WebGL shader) |
| `docs/src/components/site/Constellation.astro` | the small drawings in the list |

- **The stars are links**, moved into place each frame, so tabbing, middle
  click and screen readers work. Without JavaScript the list is still complete.
- **Colours are the site's tokens**, the shader's too, so a new ramp in
  `tokens.css` recolours the sky.
- **It stays out of the way:** drawing stops when the sky is off screen or the tab
  is hidden, there's a pause button, and with reduced motion nothing moves on its
  own. If frames are slow (no GPU), the gas stops moving and keeps its last frame.
- **No library.** All of it is about 25 KB of script.

## The old address

Until 2026-12-29 this was a [Homepage](https://gethomepage.dev) gallery on k3s at
`apps.rithviknishad.dev`. Homepage has been removed. The name now redirects here,
whatever the path: Traefik answers with a 302 (`k8s/homepage/redirect.yaml`) and
no pod is involved, so the old name needs avocado up, and this page doesn't.

```sh
just apps-deploy   # apply the redirect
just apps-dns      # one-time: point apps.rithviknishad.dev at the tunnel
```

Gatus probes the redirect itself (`apps.rithviknishad.dev`, group `public`: a
302, not followed, plus TLS expiry).

Some Ingresses still carry `gethomepage.dev/*` annotations. Nothing reads them any
more; drop them the next time you change that Ingress.
