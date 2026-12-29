---
title: "Garage: mileage and fuel spending from photos"
description: "Garage at garage.rithviknishad.dev turns photos of the odometer and the pump into a fuel log, works out mileage from full tank to full tank, and explains what fuel costs and why. REST, MCP and webhooks for other systems."
sidebar:
  label: "Garage"
  order: 15
---

[Garage](https://github.com/rithviknishad/garage) keeps the fuel log of a
person's vehicles without typing. You photograph the odometer and the pump or
bill; Claude reads the numbers, Garage checks them, works out which vehicle it
is from the odometer, and saves the fill. The first screen is the garage
itself: the chosen vehicle in 3D in front of its last mileage, and below it
the list of all vehicles, owned and shared.

**Status:** live since 2026-12-28.

```mermaid
flowchart LR
    phone[Phone app<br/>camera, offline queue] -->|https| cf[Cloudflare edge + tunnel]
    agents[Claude and agents<br/>/mcp] --> cf
    scripts[Shortcuts, scripts<br/>/api/v1] --> cf
    cf --> traefik[Traefik] --> garage
    subgraph ns[ns garage, on mars]
        garage[garage<br/>one pod] --> pvc[(garage-data 5Gi, retain<br/>SQLite + photos)]
        job[garage-backup<br/>nightly] --> pvc
    end
    garage -->|photos, no metadata<br/>vehicle names| claude[Claude API]
    garage -->|signed webhooks| other[Other systems]
    job -->|restic, encrypted| g8way[(rest-server on g8way)]
    gatus[Gatus] -->|/healthz| garage
```

| | |
|---|---|
| App | `https://garage.rithviknishad.dev` (passkeys, no passwords) |
| REST | `https://garage.rithviknishad.dev/api/v1` (bearer token), endpoints at `/api/v1/docs` |
| MCP | `https://garage.rithviknishad.dev/mcp` (bearer token) |
| Image | `ghcr.io/rithviknishad/garage:latest`, built by the garage repo on every push to main |
| Process | one ASGI process (Django, FastMCP and the built React app), SQLite |
| Node | **[mars](/platform/fleet/#mars-notes)**, pinned, to keep load off avocado |
| Replicas | exactly 1, `Recreate`: SQLite has one writer |
| Storage | `garage-data` 5 Gi on **`local-path-retain`**, on mars's disk |
| Secret | `secrets/garage.enc.yaml` → k8s Secret `garage-secret` |

The app, its tests and its README live in the garage repo. This repo holds only
the platform side: `k8s/garage/`, the secret, the probes and this page.

## How a photo becomes a fill

1. **Keep.** The photo is saved first, shrunk to 2000 px and without location
   or other metadata. A failed read never loses a fill.
2. **Read.** Claude Haiku 5.5 reads every photo. Claude Opus 5.6 reads the
   odometer a second time, and the pump too when something is off.
3. **Check.** Litres × rate has to equal the amount, both models have to agree
   on the odometer, and the odometer has to be a plausible next step for one
   of the vehicles.
4. **Save, or ask one question.** A fill saves itself only when every value is
   certain. Otherwise the app asks one thing, with the photo beside it.

`just garage-evaluate` compares what the models said with your later
corrections. Its "saved wrong" count is the one to keep at zero.

Mileage goes from full tank to full tank. It's calculated on every request and
never stored, so fixing an old fill corrects everything after it. The analysis
(spending, why it changed, whether a dearer fuel pays for itself) is
calculated too; no model writes those sentences.

## Old photos

**Settings → Add old photos** (or the first screen, while a vehicle has no
fills) takes a whole album at once. It runs on the phone, so nothing has to be
copied to a server first.

- **Dates come from the photos** (EXIF, with its time zone). A photo without one
  is never dated by guessing: the app asks. Photos within half an hour of each
  other are one fill.
- **Oldest first.** Fills are read in order, on one screen that shows what became
  of each. The questions settle each other: 15 full tanks need one answer when
  the claimed mileage is known, and three when it isn't.
- **The same album twice adds nothing** and costs nothing: a visit is recognised
  by the times of its photos.
- The app has to stay open. It keeps the screen on, and carries on where it was
  when it's opened again.

A log in another form (a notebook, a spreadsheet) comes in as CSV, with the
columns of the download.

## Adding a vehicle

Somebody who signs in for the first time is asked one thing: what do you
drive? The rest is tapping: year, engine, a look at the figures, colour and
plate.

1. **The built-in list** (`backend/garage/catalogue.py` in the garage repo, more
   than 200 Indian cars, motorcycles and scooters) answers while they type. It
   knows the kind of vehicle, its fuels and, where that's certain, the tank.
2. **Claude looks up the rest** with web search: engines, claimed mileage, tank
   and when it became E20 compliant. When the name fits several vehicles it
   asks one question back. Implausible figures are dropped, and the person
   sees and can change everything before it's saved.
3. **Answers are kept** in the database, so the same question is paid for once.

E20 and the emission norm follow from the year. Only 2023 needs a question,
because petrol vehicles had to be E20 compliant from April that year.

Without an API key the list still works, and a vehicle that isn't on it is
described by hand.

## People and sharing

Everybody has one garage. A vehicle has exactly one owner and can be shared
into other garages, to log fills or only to look. New people come in through a
one-time link: an admin's invite, or a shared vehicle.

## Exposure

Public through the tunnel, with **no Cloudflare Access gate**: the app has to
open at a pump without Tailscale, and Shortcuts and agents call the API
directly. Its own sign-in gates everything except `/healthz`, the API's
description and the sign-in itself. There is no open sign-up.

- **Tokens** are stored as hashes, can be read-only, and can't create other
  tokens, passkeys or invites.
- **Passkeys belong to the host name.** Changing `GARAGE_ORIGIN` means a new
  passkey for everybody.
- **Out of the namespace** go only DNS and HTTPS to the internet. A webhook to
  something in the cluster or on the tailnet needs a rule in
  `k8s/garage/networkpolicies.yaml`.
- The name reaches Traefik through the tunnel's **catch-all** rule, so it
  needs no `just deploy`.

## What leaves the house

The photos go to Anthropic's API, without metadata. So does what somebody types
when they add a vehicle, but not its number plate. A number plate or part of
a card number on a bill can still be in the picture. Each person has a monthly
budget for this (`GARAGE_MONTHLY_LIMIT_USD`, $5); a fill costs about $0.03 by
list price. Looking up a vehicle counts too: the first one cost $0.13, and its
answer is kept. When the budget is used up, or without an API key, the app works
and you type the numbers.

[Quits](/services/quits/#the-claude-key-and-its-limits) uses a copy of the same
Claude key, so Anthropic's console can't tell the two apart. Each app has its
own cap.

## First deploy

Done on 2026-12-28; kept for a rebuild. The image has to be on ghcr first,
which the garage repo's CI does on every push to main.

```sh
just garage-secrets        # asks for the Claude API key, prints a line for the next step
just restic-secrets        # add that line to the htpasswd
just restic-deploy         # the new client, and the policy that lets its backup in
just garage-deploy
just garage-dns
just garage-owner rithvik "Rithvik"   # prints a one-time sign-in link
just garage-backup-now     # then: just garage-status
```

Then the probes, the alert and the pulse:
`kubectl apply -k k8s/monitoring` and `just pulse-deploy`.

## Day to day

```sh
just garage-restart                 # newest image, or a changed secret
just garage-status
just garage-logs
just garage-sign-in-link <handle>   # for somebody who lost every passkey
```

To give an agent access, make a token in the app under **Connect**:

```sh
claude mcp add --transport http garage https://garage.rithviknishad.dev/mcp \
  --header "Authorization: Bearer <token>"
```

## Backups

`garage-backup` runs at 04:00 IST. It takes a consistent copy of the database
through SQLite's backup API, checks its integrity, and sends it with the
photos to [restic on g8way](/platform/storage/#off-box-backups-restic-to-g8way).
Kept: 7 daily, 4 weekly, 12 monthly. `RESTIC_PASSWORD` in `garage-secret` is
the encryption key. The two copies are on two machines: the data on mars, the
backup on g8way. mars's `rpool/var` also has the usual
[ZFS snapshots](/platform/storage/#snapshots), which cover mistakes but not
its disk.

Garage needs avocado as well as mars: the tunnel, Traefik and the cluster's
DNS run there.

To restore: scale `deploy/garage` to 0, restore the newest snapshot, put its
`garage.db` into the volume (and delete any `garage.db-wal` and `garage.db-shm`
there), put `photos/` beside it, owned by 10001, and scale back to 1.

## Memory

The pod rests at about 120 MiB, and its limit is 768 MiB because of one case:
opening a 48-megapixel HEIC photo sent straight to the API peaks at 438 MiB.
With 384 MiB, a photo that size got the server killed. Photos taken in the app
are shrunk on the phone.
