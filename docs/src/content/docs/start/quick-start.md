---
title: "Quick start"
description: "Enter the dev shell, make a change, check it and deploy it: the everyday loop, and the recipes you'll use most."
sidebar:
  order: 2
---

Every tool lives in the flake's dev shell, and every routine operation is a
`just` recipe. You need Nix with flakes; nothing else is installed globally.

## Enter the dev shell

```sh
git clone {{brand.repo}} {{brand.repoDir}}
cd {{brand.repoDir}}
nix develop          # or: direnv allow (the repo's .envrc loads it)
just                 # list every recipe
```

The shell puts `sops`, `age`, `ssh-to-age`, `nixos-anywhere`, `nixfmt`,
`cloudflared`, `kubectl`, `helm`, `helmfile`, Node and pnpm on `PATH`, and
sets `SOPS_AGE_KEY_FILE` (respecting one you already set).

## The everyday loop

```sh
$EDITOR modules/<something>.nix   # or hosts/, home/, k8s/
nix fmt                           # formatting is enforced
just eval                         # evaluate the full system config, no build
just deploy                       # build on avocado and switch to it
```

For risky changes, `just boot` stages the new generation for the next boot
instead, and `just dry` shows what activating would change. `just rollback`
switches avocado back to its previous generation.

Kubernetes workloads have their own recipes, usually `just <name>-deploy`
and `just <name>-status`; see [Kubernetes](/platform/kubernetes/). Check a
kustomize change renders with `kubectl kustomize k8s/<dir>` first.

## Recipes you'll use most

| Recipe | What it does |
|---|---|
| `just deploy` | build on the box and activate (`switch`) |
| `just boot` / `just dry` | stage for next boot / preview the change |
| `just rollback` | switch back to the previous generation |
| `just eval` | evaluate the config locally, no build |
| `just fmt` | format the Nix files |
| `just secrets` | edit `secrets/avocado.yaml` with sops |
| `just ssh` / `just ssh-root` | SSH into the box |
| `just logs [unit]` | follow the box's journal |
| `just update [input]` | bump flake inputs (changes `flake.lock`) |
| `just mon-deploy` | deploy the monitoring stack |
| `just pulse-get` | the live summary: machines up, pods, probes |
| `just site-dev` | this site on `http://localhost:4321` |

Recipes default to avocado; target another host with overrides, for example
`just host=g8way addr=g8way.local deploy`. The
[full list](/reference/recipes/) is generated from the `justfile`.

## Secrets

Secrets are sops-encrypted per host in `secrets/<host>.yaml`, plus one file
per Kubernetes workload that needs one. Edit them inside the dev shell with
`just secrets` (avocado) or `sops secrets/<file>`; they're decrypted on the
machines at activation and never written to the repo in plain text. See
[Secrets](/platform/secrets/).

## Ground rules

The repo is managed mostly through AI agents, and the same rules apply to
people: change the repo rather than the machines, keep each change small and
self-contained, update the docs in the same change, and ask before anything
destructive or live. They're spelled out in [AGENTS.md](/start/agents/).
