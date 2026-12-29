---
title: "This site"
description: "How the site at {{brand.site}} is built: Astro and Starlight in docs/, ohc.network's design tokens, one brand file, generated reference pages, the live pulse, and Cloudflare Pages."
sidebar:
  order: 5
---

The site at `{{brand.site}}` is built from `docs/` in this repo: a landing
page, the Mayfly page and these docs. A push to `main` rebuilds and deploys
it.

| | |
|---|---|
| Framework | [Astro](https://astro.build) 5 with [Starlight](https://starlight.astro.build) for the docs |
| Pages | `docs/src/pages/`: the landing page (`index.astro`), [`apps.astro`](/services/apps/), `mayfly/`, `reference/`, `design.astro` |
| Docs | Markdown in `docs/src/content/docs/<group>/<page>.md`; URL `/<group>/<page>/` |
| Brand | `docs/brand.mjs`: name, URLs, colour ramp, mark |
| Hosting | Cloudflare Pages project `systems`, custom domain `{{brand.site}}` |
| Deploy | `.github/workflows/site.yml` on every push to `main` that touches the site or its sources |

## Working on it

```sh
just site-dev      # http://localhost:4321, reloads on save
just site-build    # the production build into docs/dist, links checked
just site-check    # build + brand check (CI runs the same)
```

Both need Node and pnpm, which the dev shell provides. The first run
installs dependencies into `docs/node_modules`.

**Adding a docs page:** create `docs/src/content/docs/<group>/<page>.md`
with a `title`, a one-sentence `description` and `sidebar.order`. Platform
and Services pages appear in the sidebar on their own; Start here and Mayfly
are listed in `docs/astro.config.mjs`. Link to other pages by URL
(`/platform/networking/#cloudflare-tunnel-public-access`); the build fails
on a broken link or a missing heading anchor. Callouts are Starlight
asides (`:::note`, `:::caution`), diagrams are ```` ```mermaid ```` fences.

## Design

The look follows [ohc.network](https://ohc.network)'s site kit
(`ohcnetwork/landing`): the same semantic tokens (`background`, `muted`,
`foreground`, `muted-foreground`, `border`, `primary`, …), the emerald ramp,
a 10px radius, and four tones that re-point those tokens: **default**,
**muted**, **primary-dark** and **ink** (near-black to emerald with a glow
and a faint grid). Type is Space Grotesk for headings, IBM Plex Sans for
text and JetBrains Mono for labels and code, self-hosted through fontsource.

- `docs/src/styles/tokens.css` holds every token, both themes and the tones.
- `docs/src/styles/starlight.css` maps Starlight's palette onto them.
- `docs/src/components/site/` holds the primitives (Section,
  SectionHeader, StatBand, FeatureCard, ButtonLink, …) and
  `/design/` renders them all.
- Light and dark follow the reader's choice in the docs' theme picker, or
  their system; the landing page shares the same setting.

## Renaming the project

Nothing hard-codes the name. Everything reads `docs/brand.mjs`, and
Markdown uses placeholders such as `\{{brand.name}}` and
`\{{brand.repoDir}}` that a remark plugin (`docs/src/lib/remark-brand.mjs`)
fills in at build. The build
runs `scripts/brand-check.mjs`, which fails if the name appears anywhere
else under `docs/src/`.

To rename: edit `brand.mjs`, rename the GitHub repo, run `just site-check`,
push. The domain doesn't change with the name.

## Shared snippets

Some text appears in more than one place and must never drift. It lives
once, in `docs/src/data/`, and a docs code block whose only content is
`@snippet <name>` is replaced with it at build time
(`docs/src/lib/remark-snippets.mjs`; Starlight adds the copy button). Today
there's one: the [Mayfly setup prompt](/mayfly/using/#set-it-up-with-one-prompt)
(`mayfly-setup-prompt.txt`). It's also the **Copy prompt** card on the
Mayfly page and plain text at `/mayfly/setup.md` (an Astro endpoint, for
agents that fetch a URL). It uses the same `{{brand.*}}` placeholders, and an
unknown one fails the build.

## Generated pages

`docs/scripts/gen.mjs` runs before every build and writes
`docs/src/data/generated/` (git-ignored):

| Output | From |
|---|---|
| [just recipes](/reference/recipes/) | `just --dump --dump-format json` on the `justfile` |
| [Uptime probes](/reference/probes/) | `k8s/monitoring/gatus.yaml` |
| [Alert rules](/reference/alerts/) | every VMRule in `k8s/monitoring/` |
| [NixOS modules](/reference/modules/) | `modules/*.nix` and the comment at the top of each |
| Landing numbers | the counts above, plus commits and the first commit's date |
| `pulse.json` | a snapshot of the [pulse](/platform/pulse/), baked in for first paint and as the fallback when the endpoint can't be reached |

It also fails the build if a public Ingress in `k8s/` is missing from the
[apps page](/services/apps/#adding-or-removing-an-app).

## The live hero

The landing page's map reads `{{brand.pulse}}` every 15 seconds in the
browser. It shows **live** while the data is under a minute old, **stale**
after that, and the build-time snapshot, labelled with its date, when the
endpoint can't be reached. It never invents numbers; a machine that's down
is drawn as down. See [Pulse](/platform/pulse/) for what the endpoint
publishes and why it can't be made to do work.

## Deploying

`.github/workflows/site.yml` builds on every push to `main` that touches
`docs/`, the `justfile`, `AGENTS.md`, `modules/`, `hosts/` or `k8s/` (the
generated pages and checks read them), on a manual run, and every six hours to refresh
the baked-in pulse snapshot. Then it:

1. deploys `docs/dist` to the Cloudflare Pages project `systems` with
   wrangler;
2. makes sure the project has the custom domain `{{brand.site}}` and that
   DNS has a proxied CNAME for it (both idempotent).

It needs one repository secret, `CLOUDFLARE_API_TOKEN`, with **Account ›
Cloudflare Pages › Edit**, **Zone › DNS › Edit** and **Zone › Zone › Read**
on `{{brand.domain}}`. The account and zone IDs are looked up with that
token. Without the secret the workflow still builds (so a broken page fails
CI) and skips the deploy.

Response headers (caching for hashed assets, `X-Content-Type-Options`, a
strict referrer policy) are in `docs/public/_headers`.

Gatus probes `{{brand.site}}` with a certificate check, in the `public`
group.

The site used to be Jekyll on GitHub Pages. The same workflow now publishes
a page there for each old URL that redirects to its new home, so old links
keep working.

:::caution[Keep the Pages source on "GitHub Actions"]
The repo's **Settings → Pages → Source** must stay on **GitHub Actions**. On
"Deploy from a branch", GitHub also runs its own *pages build and
deployment* on every push to `main`, which tries to build the repo with
Jekyll and fails. That's how it was until 2026-12-23, with a red ✗ on every
commit. The redirects never depended on that build: they're deployed by the
workflow's own job.
:::
