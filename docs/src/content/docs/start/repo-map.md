---
title: "Repo map"
description: "Where everything lives in the repo: the flake, the hosts, the modules, Home Manager, the Kubernetes workloads, the secrets, the Pi and this site."
sidebar:
  order: 3
---

| Path | Purpose |
|---|---|
| `flake.nix` | inputs, `nixosConfigurations` for each host, the standalone Home Manager config, the dev shell |
| `hosts/<host>/` | host-specific config: entry point, hardware, disko (disk layout) for avocado, g8way, headless and mars |
| `modules/` | one file per system concern (ssh, zfs, k3s, tailscale, sops, cloudflared, …); see [NixOS modules](/reference/modules/) |
| `home/rithviknishad/` | Home Manager, one directory per app under `apps/<app>/` |
| `users/` | user accounts and SSH keys |
| `pkgs/` | packages built here (Claude Code pinned to a release, the Zerodha Kite MCP server) |
| `secrets/` | sops-encrypted secrets (age); recipients in `.sops.yaml` |
| `k8s/` | Kubernetes workloads on k3s, one directory each (kustomize, helmfile for monitoring) |
| `lumine/` | the Raspberry Pi: CARE in a box, operated from avocado with `just box-*` |
| `docs/` | this site: the landing page, the Mayfly page and these docs |
| `justfile` | every routine operation; see [the generated list](/reference/recipes/) |
| `AGENTS.md` | [the rules](/start/agents/) for agents (and people) changing the repo |

## In more detail

```
flake.nix                 inputs + outputs (nixosConfigurations, homeConfigurations, devShells)
justfile                  task runner: deploy, secrets, monitoring, workloads, the site
.sops.yaml                sops recipients + per-file encryption rules

hosts/avocado/            the server: default.nix, hardware.nix, disko.nix
hosts/g8way/              NUC jumpbox + k3s agent (same three files)
hosts/headless/           disposable laptop + k3s agent (same three files)
hosts/mars/               laptop k3s agent that may hold state (same three files)
modules/                  reusable NixOS modules, imported per host
users/rithviknishad.nix   the user + authorized SSH keys
home/rithviknishad/       Home Manager profile + per-app modules
pkgs/                     claude-code, zerodha-kite

k8s/
  monitoring/             VictoriaMetrics stack (helmfile + kustomize), Gatus, alerts
  care/  care-teleicu/    CARE with ABDM, and the TeleICU stack
  mayfly/                 throwaway instances: server, reaper, shared Postgres, fence
  pulse/                  the live summary for the landing page: writer + nginx
  restic/                 rest-server on g8way: the off-box backup target
  moments/                Immich v4 + its settings + nightly restic backup
  metabase/               BI over CARE (and any Postgres), behind its own login
  garage/                  vehicle mileage from photos + nightly restic backup
  blip/                   the day's tasks on a map: the release's manifests + overlay + backup
  quits/                  splitting bills from photos + nightly restic backup
  ps5-watch/              is the PS5 in its place? camera + small vision model, on mars
  care-analytics/         (namespace care) the read-only DB role Metabase uses
  immich/  kite/  suchi/  mailpit/  attic/  homepage/  …   one directory per workload

secrets/                  sops-encrypted secrets
lumine/                   the Pi: provisioning, services, backups
docs/                     this site (Astro + Starlight); content in docs/src/content/docs/
.github/workflows/        CI: build this site and deploy it to Cloudflare Pages
```

Comments in the repo explain *why* (tradeoffs, gotchas) rather than what the
code does; they're the institutional memory, and these docs link to them.
