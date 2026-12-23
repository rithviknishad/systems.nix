---
title: "Deployment & operations"
description: "Everything here runs from inside the dev shell (nix develop, or direnv allow to auto-load via .envrc), which provides all the tooling. Most tasks are wrapped in the justfile — run just to list them."
sidebar:
  label: "Deployment"
  order: 11
---

Everything here runs from inside the dev shell (`nix develop`, or `direnv allow`
to auto-load via `.envrc`), which provides all the tooling. Most tasks are
wrapped in the `justfile` — run `just` to list them.

## First install (bare metal → NixOS)

`avocado` is installed onto an existing box with
[nixos-anywhere](https://github.com/nix-community/nixos-anywhere). This
**erases both disks** and lays down the [ZFS layout](/platform/storage/).

```sh
nix run github:nix-community/nixos-anywhere -- \
  --flake .#avocado \
  --build-on remote \
  --sudo \
  rithviknishad@avocado.local
```

- `--build-on remote` builds on the x86_64 target, avoiding a cross-build from
  an arm64 Mac.
- `--sudo` is used because the source box needs a sudo password (or enable
  temporary root SSH first).
- There's also a `just install` recipe (targets `root@avocado`,
  `--build-on remote`). With overrides it installs the other hosts too (see
  [below](#targeting-another-host)).

### Installing from avocado (`--build-on local`)

[g8way, headless and mars](/platform/fleet/) were installed by running nixos-anywhere
**on avocado** and building there, rather than on the target:

```sh
# on avocado; ERASES the target disk, confirm first
nix run github:nix-community/nixos-anywhere -- \
  --flake .#g8way --build-on local -L \
  --kexec-extra-flags "--kexec-syscall" \
  --ssh-option ControlPath=none \
  root@192.168.165.36
```

- `--build-on local` builds the closure on the machine running
  nixos-anywhere and copies it over. avocado is x86_64 with a warm store, so
  nothing has to build inside the target's RAM-only installer. This only
  works from an x86_64 Linux machine, not the arm64 Mac.
- The cost is the copy. The ~2.3 GiB closure took about 23 minutes to upload
  over the LAN, so a long, quiet copy step is normal. mars's (2026-12-23)
  took about 13 minutes all told: the installer fetched ~700 paths from
  cache.nixos.org itself, and only ~70 crossed the LAN.
- `--ssh-option ControlPath=none` works around the
  [ControlMaster bug](#ssh-controlmaster-bug-on-avocado) when running from
  avocado.
- `--kexec-extra-flags "--kexec-syscall"` is only needed on hardware that
  hangs at kexec (below). headless installed without it. mars used it from
  the start, since its Ubuntu live USB ran the same 7.0 kernel.

### Install pitfalls

- **kexec can hang the box.** nixos-anywhere first kexecs from the existing OS
  into its installer. On g8way (Intel NUC5) the handover from Linux Mint's 7.0
  kernel **froze the machine**: no network, and a power cycle was the only way
  out. disko hadn't started, so the disk was untouched. The fix was
  `--kexec-extra-flags "--kexec-syscall"`, which makes kexec use the older
  `kexec_load` syscall instead of the auto-picked `kexec_file_load`. If a
  target goes silent right after the kexec step, power-cycle it and retry
  with that flag.
- **The firmware may not boot the new install.** systemd-boot registers its
  EFI entry, but mars's Dell firmware left it at the *end* of `BootOrder`,
  behind stale entries from earlier installs and the network/HTTPS boot
  options. On reboot it booted the USB stick, and without the stick it sat in
  HTTPS boot. Boot once from the firmware's one-time menu (F12 on Dell), then
  put the new entry first, with the firmware's own entry for the disk as a
  fallback:
  ```sh
  efibootmgr                      # find the new "Linux Boot Manager" on the new ESP
  efibootmgr -o <new>,<disk>,...  # the rest in their old order
  ```
  NixOS doesn't touch `BootOrder` again after the install, so this sticks.
  Entries for partitions that no longer exist are harmless once they're
  behind the new one; delete them with `efibootmgr -b <n> -B` if you like
  (mars's seven went on 2026-12-23). Then prove it with a reboot.
- **A reinstall changes the SSH host key**, and therefore the age recipient of
  hosts that decrypt with it (g8way/headless/mars). Update `.sops.yaml` and rekey
  before deploying the sops layer again (see
  [Secrets](/platform/secrets/#per-host-recipients-and-files)).

### Post-install checklist

- [ ] SSH back in as `rithviknishad`.
- [ ] Check the UEFI boot order: the new ESP's entry first (see the pitfall
      above; some firmware appends it last).
- [ ] `sudo tailscale up` to (re)join the tailnet.
- [ ] Provision the host **age key** at `/var/lib/sops-nix/key.txt` so
      [secrets](/platform/secrets/) decrypt. (avocado only. The agents decrypt
      with their SSH host key: add its recipient to `.sops.yaml` and rekey
      instead.)
- [ ] Set up **off-box `zfs send` backups** — the pool has no redundancy.
- [ ] Deploy the [k3s workloads](/platform/kubernetes/) and
      [monitoring stack](/platform/monitoring/).

## Day-2: change the system

Edit the Nix files, then apply. Two equivalent paths:

**From your Mac (remote build + activate):**

```sh
just deploy     # nixos-rebuild switch, building ON the box
just boot       # stage for next boot without activating now (safe for risky changes)
just dry        # preview what activating would change
just rollback   # revert the box to the previous generation
```

**From a Claude session on avocado** (the always-on
[Remote Control](/platform/claude-code/#always-on-remote-control) service):
the same recipes, run on the box they deploy to, so mind the
[ControlMaster bug](#ssh-controlmaster-bug-on-avocado). A switch never
restarts `claude-remote-control.service`, so the session survives its own
deploy. A change to that unit waits for a manual restart from outside.

**On the box itself (via `nh`, pointed at `/etc/nixos`):**

```sh
nh os switch    # build + activate
nh os boot      # stage for next boot
nh os build     # build only (no sudo)
```

Sanity-check without deploying:

```sh
just eval       # evaluate the whole config locally (no build)
just fmt        # format all Nix files (nix fmt)
just generations
```

## Targeting another host

The `justfile` defaults to avocado, but its `host` and `addr` variables can be
overridden on the command line. `host` picks the flake output
(`.#<host>`); `addr` is where SSH connects (as `root@<addr>`, or
`rithviknishad@<addr>` for `just ssh`). This is how
[the agents](/platform/fleet/) are handled:

```sh
just host=g8way eval                                    # evaluate .#g8way locally
just host=<host> addr=<lan-ip> install                  # DESTROYS the disk, confirm first
just host=g8way  addr=192.168.165.36 ssh-root
```

- Use the LAN IP (or `.local` name) until the host is on Tailscale. Only
  avocado has a MagicDNS name today.
- System recipes follow the overrides: `eval`, `deploy`, `boot`, `dry`,
  `rollback`, `generations`, `ssh`, `ssh-root`, `logs`, `install`.
- Secrets recipes always edit `secrets/avocado.yaml`. For another host, run
  `sops secrets/<hostname>.yaml` directly. The k8s recipes always
  use `~/.kube/avocado` (the cluster lives on avocado). Don't pass `host=`
  to `kubeconfig`: it reads `/etc/rancher/k3s/k3s.yaml` from `<addr>`, and
  only avocado has one.

### Deploying to the agents

`just deploy` builds **on the target** (`--build-host`). For the new hosts we
build on avocado instead and push the result, the same trade as the install.
This keeps compiles off the small i3s (and off headless's worn-out SSD). Run
it from avocado, with no `--build-host`:

```sh
# on avocado
NIX_SSHOPTS="-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ControlPath=none" \
  nixos-rebuild switch --flake .#headless --target-host root@192.168.165.200
```

The same for g8way (`192.168.165.36`) and mars (`192.168.165.77`). Their
MagicDNS names (`root@headless`, ...) work too, now that every agent is on the
tailnet.

This is plain `nixos-rebuild`, not a just recipe, so `NIX_SSHOPTS` from the
shell *does* apply here. Swap `switch` for `boot` or `dry-activate` as with
the recipes.

### SSH ControlMaster bug on avocado

Running recipes **from avocado** can fail with
`mm_send_fd: sendmsg: Message too long` (`mux_client_request_session: send
fds failed`). The cause is the `ControlMaster auto` multiplexing in the Home
Manager [ssh module](/platform/home-manager/#ssh-client-ssh). The workaround is
`-o ControlPath=none`, which bypasses the mux socket. How to pass it depends on
the recipe:

- `deploy` / `boot` / `dry` use `nixos-rebuild`, which reads `NIX_SSHOPTS`.
  `rollback` / `generations` / `ssh` / `ssh-root` / `logs` splice
  `NIX_SSHOPTS` straight into their `ssh` command. The justfile **exports its
  own** `NIX_SSHOPTS`, so setting it in your shell has no effect. Override
  it as a just variable instead. The override replaces the default, so
  restate the known-hosts options:
  ```sh
  just NIX_SSHOPTS="-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ControlPath=none" \
    host=g8way addr=192.168.165.36 ssh-root
  ```
- `install` does **not** use `NIX_SSHOPTS`. nixos-anywhere builds its own SSH
  options (and already disables known-hosts checking). Run it directly and add
  `--ssh-option ControlPath=none`, as in
  [Installing from avocado](#installing-from-avocado---build-on-local).

## The `just` reference

### System

| Recipe | Action |
|---|---|
| `just deploy` | build on the box + activate (`switch`) |
| `just boot` | stage for next boot |
| `just dry` | preview changes (`dry-activate`) |
| `just rollback` | revert to previous generation |
| `just eval` | evaluate config locally (no build) |
| `just fmt` | format Nix files |
| `just update [input]` | update all flake inputs (or one) |
| `just claude-code-update [version]` | pin Claude Code to an upstream release (`latest` default, `stable`, or exact) in `pkgs/claude-code`; no `flake.lock` change. See [Claude Code](/platform/claude-code/#updating) |
| `just generations` | list the box's generations |
| `just install` | fresh nixos-anywhere install (**destroys disks**) |

All of these accept `host=` / `addr=` overrides (see
[Targeting another host](#targeting-another-host)).

### Access & logs

| Recipe | Action |
|---|---|
| `just ssh` / `just ssh-root` | SSH as your user / as root |
| `just logs [unit]` | tail the box's journal (optionally one unit) |
| `just kubeconfig` | fetch kubeconfig to `~/.kube/avocado` (server → `avocado`) |

### Secrets

| Recipe | Action |
|---|---|
| `just secrets` / `just secrets-show` / `just secrets-rekey` | edit / view / re-encrypt `secrets/avocado.yaml` |
| `just mon-secrets*` | same for `secrets/monitoring.enc.yaml` |
| `just passwd` | generate a SHA-512 password hash |

### Monitoring

| Recipe | Action |
|---|---|
| `just mon-deploy` | namespace + helm release + CR layer |
| `just mon-status` | pods/svc/ingress/vmrule in `monitoring` |
| `just mon-grafana` | port-forward Grafana → `:3000` |
| `just mon-gatus` | port-forward Gatus → `:8080` |
| `just mon-logs` | port-forward VictoriaLogs → `:9428` |
| `just mon-ntfy-logs` | tail the ntfy bridge |
| `just mon-ntfy-test [topic]` | send a test push |
| `just mon-speedtest` | print the latest internet speedtest results |
| `just mon-destroy` | remove the CR layer + helm release |

> Only the recipes for the helmfile-based monitoring stack are listed here. Every
> other workload follows the same `<name>-deploy` / `-status` / `-logs` /
> `-secrets` shape — run `just --list` for the full set.

> [Mayfly](/mayfly/overview/) adds a few beyond that shape: `mayfly-warm-now` (build
> the golden database for today's images), `mayfly-goldens`,
> `mayfly-reap-now` / `mayfly-reap-all` (the kill switch), `mayfly-smoke`
> (end-to-end check through DNS and the tunnel) and `mayfly-mcp-add`.

> The `box-*` recipes drive **lumine** (the Raspberry Pi running
> [CARE in a box](/services/care-box/)) instead: same machine you run them from
> (avocado or the Mac, the box's control plane), over SSH to `lumine`.

> The `justfile` connects over Tailscale MagicDNS (`avocado`) by default and
> disables `known_hosts` checking (`NIX_SSHOPTS`) so deploys don't trip over
> stale host keys (a reinstalled host has a new key).

## Deploying the Kubernetes workloads

```sh
just kubeconfig                    # once
kubectl apply -f k8s/sample.yaml   # smoke test
kubectl apply -k k8s/immich        # after creating k8s/immich/secret.yaml
just mon-deploy                    # monitoring stack (infra telemetry)
just apps-deploy                   # app gallery (apps.rithviknishad.dev)
just mayfly-deploy                 # Mayfly: throwaway instances (mayfly.rithviknishad.dev)
```

See [Kubernetes](/platform/kubernetes/) and [Monitoring](/platform/monitoring/) for the
per-workload details.

## Publishing the site

The site at `{{brand.site}}` (the landing page, the Mayfly page and these
docs) is an Astro + Starlight project in `docs/`. A push to `main` builds it
with GitHub Actions (`.github/workflows/site.yml`) and deploys it to
Cloudflare Pages; the one secret it needs is a Cloudflare API token. Preview
locally:

```sh
just site-dev      # http://localhost:4321
just site-check    # the CI build: generated pages, brand check, link check
```

How it's built, what's generated from the repo, and how deploys work are on
[This site](/start/this-site/).
