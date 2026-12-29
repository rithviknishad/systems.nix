---
title: "Quits: splitting expenses from a photo of the bill"
description: "Quits at quits.rithviknishad.dev splits expenses between friends. Claude reads the photographed bill, plain code checks the sums and splits it, and it asks one question when something is uncertain. Friends join through a group link."
sidebar:
  label: "Quits"
  order: 17
---

[Quits](https://github.com/rithviknishad/quits) splits expenses with friends,
and takes the place of the Settle Up app. You photograph a bill; Claude reads
the lines, plain code checks the sums and splits them, and Quits asks one
question when something is uncertain. Friends join through a group link and tap
their name.

**Status:** live since 2026-12-28.

```mermaid
flowchart LR
    phone[Phones<br/>group link] -->|https| cf[Cloudflare edge + tunnel]
    cf --> traefik[Traefik] --> quits
    subgraph ns[ns quits, on mars]
        quits[quits<br/>one pod] --> pvc[(quits-data 5Gi, retain<br/>SQLite + photos)]
        job[quits-backup<br/>nightly] --> pvc
    end
    quits -->|photos of bills| claude[Claude API]
    job -->|restic, encrypted| g8way[(rest-server on g8way)]
    gatus[Gatus] -->|/healthz| quits
    settleup[Settle Up MCP pod] -.->|just quits-import, once| quits
```

| | |
|---|---|
| App | `https://quits.rithviknishad.dev` (a group link; passkeys are optional) |
| Image | `ghcr.io/rithviknishad/quits:latest`, built by the quits repo on every push to main |
| Process | one container on port 8000, SQLite |
| Node | **[mars](/platform/fleet/#mars-notes)**, pinned, to keep load off avocado |
| Replicas | exactly 1, `Recreate`: SQLite has one writer |
| Storage | `quits-data` 5 Gi on **`local-path-retain`**, on mars's disk |
| Secret | `secrets/quits.enc.yaml` → k8s Secret `quits-secret` |

The app lives in the quits repo. This repo holds only the platform side:
`k8s/quits/`, the secret, the probes and this page. It has the same shape as
[Garage](/services/garage/).

## How a bill becomes an expense

1. **Keep.** The photo is saved first, shrunk to 2000 px and without location
   or other metadata. Without a connection it waits on the phone.
2. **Read.** Claude Haiku 5.5 lists the lines, and whether each is for the table
   or one person's own. When the sum fails or a digit is unclear, Claude Opus
   5.6 reads it again.
3. **Check.** Plain code compares lines and tax with the total. No model does a
   sum or touches a balance.
4. **Save, or ask one question.** An expense saves itself only when every value
   is certain. Otherwise Quits asks: "4 thalis, 5 of you. Who didn't have one?"
   After the same answer twice it stops asking.

A sentence works like a photo, and a saved split can be corrected in words.
Balances are calculated on every request and never stored.

**None of it needs Claude.** Adding an expense by hand is an amount, a name and
Save; dishes, amounts, payer and day are changed with a tap; every question can
be skipped; and a switch in Settings turns Claude off for that phone. Who an
expense starts with is worked out from the group's last expenses, not by a
model: in a group of twenty that's the few who usually go out together.

## Exposure

Public through the tunnel, with **no Cloudflare Access gate**: a friend has to
get in with nothing but the link.

- **A group link is the key to its group.** Whoever has it can come in, so send
  it only to the people in the group.
- **A name belongs to the first phone that taps it.** Another phone has to be let
  in, by the first one or by somebody in the group. Somebody else can let it into
  that one group only.
- **One person is one profile** with one UPI ID, in all their groups. Joining one
  group never opens another: somebody in the other one has to let them in. Only
  the person themselves can change their UPI ID, and their groups see it change.
- **Admins** can delete a group, choose admins and take people out. A deleted
  group can be brought back for 30 days; then it and its photos are gone, also
  from the backups once those have rotated out.
- **Public doors are rate-limited** per address (Cloudflare's
  `CF-Connecting-IP`): joining, asking to be let in, signing in.
- **Passkeys are optional**, and belong to the host name. Changing
  `QUITS_ORIGIN` breaks them and every group link already sent.
- **Out of the namespace** go only DNS and HTTPS to the internet. **In** come
  only Traefik and Gatus.
- The name reaches Traefik through the tunnel's **catch-all** rule, so it needs
  no `just deploy`.

## The Claude key and its limits

Quits uses **Garage's Claude API key**; `just quits-secrets` copies it over.
Anthropic's console therefore can't tell the two apart, and a limit set there
covers both. Each app has its own cap:

| Setting in `k8s/quits/quits.yaml` | Value | Covers |
|---|---|---|
| `QUITS_MONTHLY_LIMIT_USD` | $2 | one person, per month |
| `QUITS_TOTAL_LIMIT_USD` | $10 | everybody together, per month |

A test bill with 7 lines and 3 taxes cost $0.0009 and took 10 seconds; the second
look at it cost $0.03. Without a key, or when the cap is reached, the app
works and you type the expense.

A new key has to go into both secrets, followed by `just garage-deploy`,
`just garage-restart`, `just quits-deploy` and `just quits-restart`. To give
Quits a key of its own, change only `secrets/quits.enc.yaml`.

To Anthropic's API go the photos of bills, the names in the group, and the
sentences people type. A bill can show a name, an address or part of a card
number. Balances and other expenses never go there.

## First deploy

Done on 2026-12-28; kept for a rebuild. The image has to be on ghcr first, which
the quits repo's CI does on every push to main. Run these on avocado, in the dev shell:

```sh
just quits-secrets         # copies Garage's Claude key, prints a line for the next step
just restic-secrets        # add that line to the htpasswd
just restic-deploy         # the new client, and the policy that lets its backup in
just quits-deploy
just quits-dns
just quits-owner rithvik "Rithvik"   # prints a one-time sign-in link
just quits-import rithvik  # the groups and expenses from Settle Up
just quits-backup-now      # then: just quits-status
```

Then the probes, the alert and the pulse:
`kubectl apply -k k8s/monitoring` and `just pulse-deploy`. Not earlier: both
probes would report Quits as down.

avocado has no personal age key, so these recipes read with the host's key
through `sudo`; see [Editing secrets](/platform/secrets/#editing-secrets).

To see what the real models make of a bill, without saving anything:
`kubectl -n quits exec -i deploy/quits -- python manage.py try_reading < bill.jpg`.

## Coming from Settle Up

`just quits-import <handle>` runs `k8s/quits/settleup-dump.py` inside the
[Settle Up MCP](/services/settle-up-mcp/) pod, which holds the login, and pipes
what it prints into Quits' `import_settleup`. It only reads from Settle Up, and
nothing is stored on the way.

A group is kept only if every balance comes out as Settle Up shows it, within a
rupee of rounding. It can run again while friends still use the old app: it
brings what is new or changed there, and leaves alone what was changed in Quits.
A dry run on 2026-12-28 matched every balance.

## Day to day

```sh
just quits-restart                 # newest image, or a changed secret
just quits-status
just quits-logs
just quits-sign-in-link <handle>   # for somebody who can't get in any more
```

## Backups

`quits-backup` runs at 04:30 IST. It takes a consistent copy of the database
through SQLite's backup API, checks its integrity, and sends it with the
photos to [restic on g8way](/platform/storage/#off-box-backups-restic-to-g8way).
Kept: 7 daily, 4 weekly, 12 monthly. `RESTIC_PASSWORD` in `quits-secret` is the
encryption key. The two copies are on two machines: the data on mars, the
backup on g8way.

To restore: scale `deploy/quits` to 0, restore the newest snapshot, put its
`quits.db` into the volume (and delete any `quits.db-wal` and `quits.db-shm`
there), put `photos/` beside it, owned by 10001, and scale back to 1.

## Memory

The limit is Garage's, 768 MiB, because Quits opens the same kind of photos:
one 48-megapixel HEIC [took Garage to 438 MiB](/services/garage/#memory). At
rest the container uses about 70 MiB.
