---
title: "Overview"
description: "What {{brand.name}} is: four NixOS machines and a Raspberry Pi, declared in one repo, running a k3s cluster, its workloads and the monitoring around them."
sidebar:
  order: 1
---

**{{brand.name}}** is one repository that declares a small fleet of machines
and everything running on them: the operating systems, the disks, the
secrets, the network, a Kubernetes cluster, its workloads, and the monitoring
that watches all of it. Nothing is configured by hand on the machines; the
repo is the source of truth, and the docs you're reading live in it too.

## The machines

| Machine | Role | Hardware | Notes |
|---|---|---|---|
| `avocado` | k3s **server** and home of nearly every workload and volume | Intel i7-8550U (4C/8T), 32 GB, two SATA SSDs | ZFS stripe (no redundancy); its screen is a btop kiosk |
| `g8way` | k3s **agent** and jumpbox | Intel NUC5i3RYB (2C/4T), 16 GB | Cinnamon desktop with the cluster tools |
| `headless` | k3s **agent**, disposable | HP 348 G7 laptop (2C/4T), 16 GB | Its NVMe reports SMART FAILED, so it holds nothing |
| `mars` | k3s **agent** | Dell Latitude 5520 laptop (4C/8T), 16 GB | Healthy disk, so workloads pinned to it may keep their volumes there |
| `lumine` | CARE in a box | Raspberry Pi 5, 2 GB, NVMe over USB | Raspberry Pi OS, operated from avocado with `just box-*` |

The three x86 machines run **NixOS** on **ZFS**, installed remotely with
nixos-anywhere and deployed with `just deploy`. They form one **k3s**
cluster over **Tailscale**; the agents are tainted, so only workloads that
opt in run there. The public reaches services through a **Cloudflare
Tunnel**, so nothing listens on the internet. **sops-nix** keeps every secret
encrypted in the repo. **VictoriaMetrics**, Grafana, Gatus and ntfy watch the
machines, the disks and the services. See [The fleet](/platform/fleet/) for
the hardware and [Architecture](/platform/architecture/) for how it fits
together.

## What runs on it

- **CARE**, the open-source EMR, in several forms: a full deployment with
  ABDM and TeleICU, plug hosts, and [CARE in a box](/services/care-box/) on
  the Pi.
- **[Mayfly](/mayfly/overview/)**, which hands agents and people throwaway
  CARE instances with a fresh database, a public URL and an expiry.
- [Metabase](/services/metabase/), for questions and dashboards over the
  CARE database, behind a login.
- Personal services: [Moments](/services/moments/) (Immich v4) for photos
  and video, the original [Immich](/platform/kubernetes/) (being phased out),
  [Kite](/services/kite/), [Suchi](/services/suchi/),
  [Garage](/services/garage/) for vehicle mileage,
  [Blip](/services/blip/) for the day's tasks on a map,
  [Quits](/services/quits/) for splitting bills with friends (not deployed
  yet),
  [Mailpit](/services/mailpit/), MCP servers, an [Attic](/services/attic/)
  Nix cache, and [one page](/apps/) that lists every public app.
- [ps5-watch](/services/ps5-watch/), an experiment that checks by camera
  whether the PS5 is in its place.
- **[Pulse](/platform/pulse/)**, the read-only live summary behind this
  site's front page.

## How these docs are organised

| Section | What's in it |
|---|---|
| Start here | This page, the [quick start](/start/quick-start/), the [repo map](/start/repo-map/), the [rules agents follow](/start/agents/) and how [this site](/start/this-site/) works |
| Platform | One page per layer: architecture, the fleet, NixOS modules, Home Manager, storage, secrets, networking, Kubernetes, monitoring, pulse, deployment, Claude Code |
| Mayfly | Throwaway instances: what runs where, templates, using it, hosts and DNS, the fence, operating it |
| Services | One page per bigger workload |
| Reference | Generated from the repo on every build: every `just` recipe, uptime probe, alert rule and NixOS module |
| Field notes | Incidents and gotchas, linked to the pages that explain them |

## Fast facts

| | |
|---|---|
| OS | NixOS `nixos-unstable`, `stateVersion = 26.11` |
| Root filesystems | ZFS on every NixOS host; avocado's `rpool` stripes two disks with no redundancy |
| Orchestrator | k3s: avocado is the server (embedded etcd, Traefik); g8way, headless and mars are tainted agents |
| Private access | Tailscale MagicDNS (`avocado`, `g8way`, `headless`, `mars`, `lumine`) |
| Public access | Cloudflare Tunnel to Traefik, under `*.rithviknishad.dev` |
| Secrets | sops-nix with age keys |
| Operations | Everything routine is a `just` recipe; see [the full list](/reference/recipes/) |

New here? Read [Architecture](/platform/architecture/) for the big picture,
then the page for whichever layer you care about.
