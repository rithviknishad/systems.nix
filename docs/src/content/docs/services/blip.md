---
title: "Blip: the day's tasks on a map"
description: "Blip at blip.rithviknishad.dev shows real tasks as missions on a map and says which one is next. Self-hosted for one person, on mars, with an MCP server for agents and a nightly backup to g8way."
sidebar:
  label: "Blip"
  order: 16
---

[Blip](https://github.com/rithviknishad/blip) turns real tasks into missions on
a map, where they happen, and says which one comes next. It's made for one
person: one installation, one account. It works offline, sends alerts to the
phone, and agents can plan the day through MCP.

**Status:** live since 2026-12-28, version 0.5.0, with the AI and the voice on
([below](#ai-and-voice)).

```mermaid
flowchart LR
    phone[Phone or desktop] -->|https| cf[Cloudflare edge + tunnel]
    agents[Claude and agents] -->|/mcp| cf
    cf --> traefik[Traefik on avocado] --> web
    subgraph ns[ns blip, all on mars]
        web[blip-web<br/>nginx: page + map] --> api[blip-api]
        web --> mcp[blip-mcp] --> api
        api --> pg[(Postgres 5Gi, retain)]
        api --> redis[Redis<br/>nothing on disk]
        maps[blip-maps] --> pg
        maps --> tiles[(blip-map 2Gi)]
        web --> tiles
        alerts[blip-alerts] --> pg
        job[blip-backup<br/>nightly] --> pg
    end
    maps -->|streets| protomaps[Protomaps]
    api -->|no coordinates| ai[Claude API, ElevenLabs]
    alerts -->|encrypted| push[Push services]
    job -->|restic, encrypted| g8way[(rest-server on g8way)]
    gatus[Gatus] -->|/health/| web
```

| | |
|---|---|
| App | `https://blip.rithviknishad.dev` (username and password) |
| MCP | `https://blip.rithviknishad.dev/mcp` (a key made in the app) |
| Images | `ghcr.io/rithviknishad/blip-{web,api,mcp}`, built by the blip repo for each `v*` tag |
| Node | **[mars](/platform/fleet/#mars-notes)**, pinned, to keep load off avocado |
| At rest | about 370 MiB of memory for all seven pods |
| Storage | Postgres 5 Gi on **`local-path-retain`**; the map, 2 Gi on `local-path` |
| Secrets | `secrets/blip.enc.yaml` → k8s Secrets `blip-secrets` and `blip-backup` |

## Where the manifests come from

`k8s/blip/base/` is a copy of the release's own `deploy/k8s/base`. **Never edit
it**: `just blip-upgrade` replaces it. Everything this cluster needs on top is
beside it:

| File | What it adds |
|---|---|
| `kustomization.yaml` | the settings, mars, the `restricted` pod security level, a volume for Postgres that outlives its claim |
| `ingress.yaml` | the public name |
| `networkpolicies.yaml` | default-deny in both directions |
| `backup.yaml` | the nightly backup |

It's a copy and not a kustomize remote base, because kustomize fetches the
whole repo (~96 MB, mostly pictures) on every render, and on the first day that
already ran into a timeout.

## Exposure

Public through the tunnel, with **no Cloudflare Access gate**: the app has to
open on a phone without Tailscale, and agents call `/mcp` directly. The name
reaches Traefik through the tunnel's **catch-all** rule, so it needs no `just
deploy`.

- **There is no sign-up.** Accounts are made only with `just blip-owner`.
- **Logins are limited to 10 a minute per username**, not per address, so a
  forged client address doesn't get around it.
- **Agents** use keys made under Settings, Agents. A key can be read-only, and
  never sees positions, notes or arrival times.
- **Anybody can read** the page itself, the map files and `/config.json`. The
  last has the point where the map opens, so if you set `BLIP_MAP_CENTER`, use
  the middle of a city, never a home.
- **Out of the namespace** go only DNS, HTTPS to the internet (place search,
  the map, push services, AI) and the backup.

## AI and voice

On since 2026-12-28. Claude understands what you type or say, plans the day and
says why; ElevenLabs hears you and speaks. No AI gets a coordinate.

Voice is **push to talk** since 0.4.0: hold the microphone, talk, let go to send.
Slide left to throw it away; slide up, or tap instead, to talk hands-free until
"Send". The microphone is on only in that time. Before, it stayed open and silence
decided when a sentence was over, which outdoors ended and sent at random.

While you talk, the page sends the sound straight to ElevenLabs, with a pass that is
good for one press and 90 seconds. Blip can't see how much of that is used, so it
counts every press as the full 90 seconds, $0.007, and ElevenLabs bills less.
`BLIP_MONTHLY_LIMIT` is the most that all of it may cost in a month by that count,
$10; after that you tap and type.

**Places nearby** (0.5.0): "find food nearby", "the closest pharmacy", "biryani". The
AI only names the kind of place; the phone finds the closest five in the map tiles
that `blip-maps` keeps here, so no position leaves it. It works where an area is
unlocked, up to 3 km away. The map has no ratings and hardly any opening hours, so
each place has a button to Google Maps.

To change a key:

1. `just blip-secrets`: `ANTHROPIC_API_KEY`, or `ELEVENLABS_API_KEY` with the
   permissions "Speech to Text" and "Text to Speech".
2. `just blip-deploy`, then `just blip-restart`: the pods read keys only when
   they start.

To switch one off, set its provider to `off` in `k8s/blip/kustomization.yaml`
and deploy. `BLIP_TEXT_PROVIDER` is Claude, `BLIP_STT_PROVIDER` hears and
`BLIP_TTS_PROVIDER` speaks. On a new install, fill in the keys before the first
`just blip-deploy`: with a provider on and no key, its requests fail and the
rest of Blip works.

## First deploy

Done on 2026-12-28; kept for a rebuild.

```sh
just blip-secrets        # makes the random values, prints a line for the next step
just restic-secrets      # add that line to the htpasswd
just restic-deploy       # the new client, and the policy that lets its backup in
just blip-deploy
just blip-dns
just blip-owner <name>   # asks for the password
just blip-backup-now     # then: just blip-status
```

Then the probes, the alert and the pulse:
`kubectl apply -k k8s/monitoring` and `just pulse-deploy`.

`blip-maps` fetches a coarse map of the world by itself (15 MB). Streets come in
areas, when you unlock one in the app.

:::note[A new public name can take half an hour]
Looking a name up before its DNS record exists makes some resolvers remember
"no such name" for up to 30 minutes. On the first day the app loaded only now
and then from avocado for that reason, while everything behind it was fine.
:::

## Day to day

```sh
just blip-status
just blip-logs             # or: just blip-logs maps, web, alerts, mcp
just blip-password <name>  # also ends every session
just blip-restart          # after a changed secret
```

To give an agent access, make a key in the app under Settings, Agents:

```sh
claude mcp add --transport http blip https://blip.rithviknishad.dev/mcp \
  --header "Authorization: Bearer <key>"
```

**Upgrade.** Unlike [Garage](/services/garage/), a restart doesn't bring a new
version: the release is pinned in `base/`.

```sh
just blip-backup-now       # an older version may not understand a migrated database
just blip-upgrade 0.6.0    # then read the diff
just blip-deploy
```

## Backups

`blip-backup` runs at 04:15 IST. It dumps the database and sends it to
[restic on g8way](/platform/storage/#off-box-backups-restic-to-g8way). Kept: 7
daily, 4 weekly, 12 monthly. `RESTIC_PASSWORD` in the Secret `blip-backup` is
the encryption key. This replaces Blip's own backup image (age and rclone), so
there's one backup system to watch.

The map isn't in it: Blip downloads the unlocked areas again.

To restore, never overwrite the database. Restore the newest snapshot's
`blip.dump` with restic, load it into a new database beside the old one, look
at it, then swap the names:

```sh
kubectl -n blip exec blip-postgres-0 -- createdb -U blip blip_restored
kubectl -n blip exec -i blip-postgres-0 -- \
  pg_restore -U blip --no-owner --exit-on-error -d blip_restored < blip.dump
kubectl -n blip scale deploy/blip-api deploy/blip-maps deploy/blip-alerts --replicas=0
kubectl -n blip exec blip-postgres-0 -- psql -U blip -d postgres \
  -c 'ALTER DATABASE blip RENAME TO blip_old' -c 'ALTER DATABASE blip_restored RENAME TO blip'
kubectl -n blip scale deploy/blip-api deploy/blip-maps deploy/blip-alerts --replicas=1
```

Blip needs avocado as well as mars: the tunnel, Traefik and the cluster's DNS
run there.
