---
title: "Cluster nodes"
description: "The four NixOS hosts in the flake: avocado, the only k3s server and home of nearly every workload and PVC, and the k3s agents g8way, headless and mars, each brought up one layer at a time."
sidebar:
  label: "The fleet"
  order: 2
---

The flake now defines **four NixOS hosts**. `avocado` is still the whole
show: the only k3s server and the home of every workload and PVC, except the
off-box backup target on g8way and [three workloads on mars](#how-scheduling-works). `g8way`, `headless` and `mars` are k3s
**agents** (workers), brought up one layer at a time.

:::note[Where things stand]
Both g8way and headless now run NixOS (installed
with nixos-anywhere), with the sops (password) and Tailscale layers, and
both are on the tailnet. g8way also has its desktop/jumpbox layer (Cinnamon,
Home Manager, cluster tools + admin kubeconfig). Since 2026-11-04 both are
**k3s agents** (tainted, opt-in only), and every node talks over the
tailnet. **mars** (a Dell laptop) followed on 2026-12-23: installed, on the
tailnet and joined as a third tainted agent the same day (see
[mars rollout](#mars-rollout-2026-12-23)). Details per phase
[below](#phased-rollout).
:::

## The hosts

| | `avocado` | `g8way` | `headless` | `mars` |
|---|---|---|---|---|
| Role | k3s **server** (control plane, embedded etcd), all workloads + PVCs (but the backup target and what is pinned to mars), kiosk | k3s **agent** + **jumpbox** (Cinnamon desktop, cluster tools) + restic **backup target** ([Storage](/platform/storage/#off-box-backups-restic-to-g8way)) | k3s **agent**, **disposable** (no state, no display) | k3s **agent**, no display; may hold **state** for workloads pinned to it |
| Hardware | Intel i7-8550U, UEFI | Intel NUC5i3RYB (i3-5010U 2C/4T), 16 GB | HP 348 G7 laptop (i3-8130U 2C/4T), 16 GB | Dell Latitude 5520 laptop (i3-1125G4 4C/8T), 16 GB DDR4-3200 |
| Disk(s) | WD 120 GB + Crucial 250 GB SATA, ZFS **stripe** | Gigabyte GP-GSTFS31240GNTD 240 GB SATA SSD, single-disk ZFS | Samsung PM951 256 GB NVMe, single-disk ZFS, **SMART FAILED** | Samsung PM9A1 256 GB NVMe (behind Intel VMD), single-disk ZFS, SMART healthy |
| LAN NIC | `enp2s0` | `enp0s25` (Intel I218-V) | `enp1s0` (Realtek RTL8111) | `enp0s31f6` (Intel I219-V) |
| MAC | not recorded | `94:c6:91:14:ea:af` | `38:22:e2:ed:12:21` | `00:be:43:02:dd:8f` |
| LAN IP (DHCP) | `192.168.165.202` | `192.168.165.36` | `192.168.165.200` | `192.168.165.77` |
| mDNS | `avocado-2.local` today (see [Networking](/platform/networking/#mdns-avocadolocal)) | `g8way.local` (was `nuc.local` under Mint) | `headless.local` (was `minty.local` under Mint) | `mars.local` |
| Tailnet | `avocado`, `100.123.72.40` | `g8way`, `100.67.66.5` (tagged). Mint's old `nuc` node (`100.91.248.99`) is stale; remove it from the admin console | `headless`, `100.82.118.4` (tagged) | `mars`, `100.96.81.3` (tagged) |
| sops | own age key at `/var/lib/sops-nix/key.txt`, `secrets/avocado.yaml` | SSH host key, `secrets/g8way.yaml` | SSH host key, `secrets/headless.yaml` | SSH host key, `secrets/mars.yaml` |
| Previously | Ubuntu | Linux Mint, hostname `nuc` | Linux Mint, hostname `minty` | NixOS, hostname `teleicu-poc` |

Per-host details (BIOS, kernel modules, SMART numbers) live as comments in
each `hosts/<host>/{default,hardware,disko}.nix`.

### Finding a host on the LAN

The router can't do DHCP reservations, so LAN IPs may move. That's why the
MACs are recorded. To find a host again:

```sh
nmap -sn 192.168.165.0/24 | grep -i -B2 94:c6:91:14:ea:af   # g8way
nmap -sn 192.168.165.0/24 | grep -i -B2 38:22:e2:ed:12:21   # headless
nmap -sn 192.168.165.0/24 | grep -i -B2 00:be:43:02:dd:8f   # mars
```

Once a host is on Tailscale, use its MagicDNS name instead. It doesn't change
with DHCP.

### g8way notes

- **SMART healthy** at probe time (2026-11-04): 99% life left, 0
  reallocated/uncorrectable sectors. It has 4 old interface CRC errors from
  power-on hours 17–18, with none since. That points to a loose SATA
  connector, not the flash. Reseat it if the count grows.
- An LG 4K monitor ("LG HDR 4K") is attached. The NUC5's HDMI is **1.4**
  (4K at 30 Hz at best), so use **mini-DisplayPort** for 4K60. As of
  2026-11-04 it's on **HDMI** (`HDMI-A-2`), running 3840x2160 at 30 Hz. Moving
  the cable to mini-DP needs no config change.
- Its Intel 7265 Wi-Fi/BT works (firmware enabled), but the node uses
  Ethernet.

### g8way: desktop and jumpbox

g8way is the place to watch the cluster from: a Cinnamon desktop on the
attached monitor, plus the CLI tools over SSH.

- **Desktop:** Cinnamon on LightDM (`modules/desktop-cinnamon.nix`),
  PipeWire, Bluetooth/blueman, and NetworkManager through Cinnamon's network
  applet. Log in as `rithviknishad` with the sops-managed password. There's no
  autologin. The sleep targets are masked (`hosts/g8way/default.nix`), so the
  k3s node can never idle-suspend.
- **Graphics:** HD 5500 on the `modesetting` X driver, VA-API through iHD
  (`LIBVA_DRIVER_NAME=iHD`, `intel-vaapi-driver` kept as the i965 fallback).
  Check with `vainfo`.
- **Cluster access:** `modules/jumpbox.nix` installs `kubectl`, `k9s`,
  `stern`, `helm`, `helmfile`, `kubectx` and friends. It also decrypts
  avocado's admin kubeconfig (sops key `kubeconfig` in `secrets/g8way.yaml`,
  `server: https://avocado:6443` via MagicDNS) to `/run/secrets/kubeconfig`,
  with `KUBECONFIG` pointing at it in every session. `kubectl get nodes`
  works out of the box. Lens reads `~/.kube` by default, so add
  `/run/secrets/kubeconfig` in its kubeconfig settings.
- **Home Manager:** the same `home/rithviknishad` profile as avocado (zsh,
  kitty, Firefox, Zed, Lens, ...), which also puts the **personal SSH key** at
  `/run/secrets/rithviknishad/ssh_id_ed25519`. That's a deliberate tradeoff,
  see [Secrets](/platform/secrets/#how-the-box-consumes-secrets).
- **nh:** imported, and the repo is cloned at `{{brand.repoDir}}` (as
  `rithviknishad`, over SSH with the sops key, 2026-11-04), so `/etc/nixos`
  resolves. GitHub's ed25519 host key was checked against its published
  fingerprint before going into `~/.ssh/known_hosts`. `nh os switch` on g8way
  builds **whatever is pushed and pulled**, so commit and push from avocado,
  then `git pull` on g8way first. The clone predates the g8way commits, so
  `nh os` there needs that pull. Day-2 deploys normally still go from
  avocado.

:::note[First switch to a desktop doesn't start it]
`nixos-rebuild switch`
changes the default target to `graphical.target` but doesn't start it on a
box that booted into multi-user. After the first desktop deploy, run
`systemctl start display-manager` on the host (or reboot). Later switches
are fine.
:::

### headless notes

- **SMART FAILED**: 103% of rated endurance used, critical warning `0x04`
  (NVM subsystem reliability degraded), ~33k power-on hours. Spare is still
  100% with 0 media errors, so it isn't dying right now, but it can go at any
  time. The node is therefore **disposable**. When the disk dies, swap it and
  reinstall. There is nothing to restore. Monitoring acknowledges the failure
  and alerts only if it gets worse (see [Phase 4](#phase-4-monitoring)).
- It's a laptop running as a server. Its config ignores the lid switch in
  every power state and disables the `sleep`/`suspend`/`hibernate`/
  `hybrid-sleep` targets. Otherwise logind would suspend it on lid close,
  which takes the node off the network and looks exactly like a crash.

### mars notes

- **Named for the fourth planet**, as the cluster's fourth k3s node. It's a
  small rocky planet rather than a giant (16 GB for now), but solid ground:
  its disk is healthy, so workloads may be pinned here *with* their volumes.
- **Probed 2026-12-23** over SSH from an Ubuntu 26.04 live USB. The NVMe held
  an older NixOS install (pool `rpool`, hostname `teleicu-poc`), which the
  install wipes.
- **SMART healthy**: 38% of rated endurance used (44 TB written), spare
  100%, 0 media errors, ~10k power-on hours. Unlike headless, it can keep
  `local-path` volumes for workloads pinned to it. They live on its
  snapshotted `rpool/var`, but it's a single disk: snapshots are undo, not
  backup.
- **Intel VMD.** The BIOS storage mode is "RAID On", so the NVMe sits behind
  VMD and `vmd` has to be in the initrd (`hosts/mars/hardware.nix`). Switching
  the BIOS to AHCI/NVMe would drop that need. It isn't required.
- **RAM.** 2 × 8 GB DDR4-3200 SODIMM fills both slots. An upgrade means
  replacing both with a matched pair: DDR4-3200 260-pin SODIMM, 1.2 V,
  non-ECC, up to 2 × 32 GB. None is planned, and nothing in the config
  depends on the amount.
- **A laptop as a server**: the same lid and sleep handling as headless. Its
  battery is down to ~49% of design capacity and sits on AC around the clock,
  so `battery-charge-limit.service` caps charging at 50–60% (Dell's Custom
  charge mode, which the firmware keeps; the unit re-asserts it every boot).
  What's left rides out a short power cut.
- **Ubuntu 26.04 boots kernel 7.0**, the same that froze g8way at the kexec
  step, so its install uses `--kexec-syscall` from the start (see
  [Deployment](/platform/deployment/#install-pitfalls)).

## Phased rollout

Each host is brought up in small layers, so a broken layer never costs a
reinstall.

| Phase | What | g8way + headless | mars |
|---|---|---|---|
| 1 | Minimal NixOS via nixos-anywhere: SSH, ZFS, user, mDNS (mars: plus lid, sleep and battery cap) | **Done** on both | **Done** 2026-12-23 |
| 2 | Layers: sops, password, Tailscale, (g8way) desktop + Home Manager + jumpbox tools | **Done** on both (g8way's desktop/jumpbox deployed 2026-11-04) | **Done** 2026-12-23 (no desktop, no Home Manager) |
| 3 | Join as k3s agents over the tailnet (tainted, opt-in only) | **Done** 2026-11-04 (avocado needed a one-off `--cluster-reset`, see below) | **Done** 2026-12-23 |
| 4 | Monitoring for the new nodes: host ZFS/SMART metrics, Vector logs, Gatus probes | **Done** 2026-11-04 | **Done** 2026-12-23 |

### Phase 1: minimal install (done)

Both hosts were installed with nixos-anywhere, **building on avocado**
(`--build-on local`) and targeting their LAN IPs. headless
(`192.168.165.200`) went through first try. g8way (`192.168.165.36`) froze
at the kexec step on its first attempt. It needed a power cycle (the disk was
untouched) and went through with `--kexec-extra-flags "--kexec-syscall"`. See
[Deployment](/platform/deployment/#install-pitfalls). Uploading the ~2.3 GiB closure from avocado took about 23 minutes, so
expect a long, quiet copy step.

The first generation has only `base`, `ssh`, `zfs`, `avahi` and the user. With
no sops, `rithviknishad` has **no password**: it's SSH-key only, and admin
work (deploys, anything needing root) goes through **root's key**. That's
why the user's `hashedPasswordFile` is wired in `modules/sops.nix` rather than
`users/rithviknishad.nix` (see [Secrets](/platform/secrets/)).

### Phase 2: layers

1. **sops** (done on both). The host decrypts with its **SSH host key**
   (sops-nix's default), so there's no key to provision. After install, derive
   its age recipient, add it to `.sops.yaml` with a rule for
   `secrets/<hostname>.yaml`, and encrypt that file:
   ```sh
   ssh-keyscan -t ed25519 192.168.165.200 | ssh-to-age
   ```
   Each host gets **its own secrets file** with just what it needs (password
   hash, Tailscale auth key, k3s join token). It is not a recipient of
   `secrets/avocado.yaml`. Details on the
   [Secrets](/platform/secrets/#per-host-recipients-and-files) page.
   `secrets/g8way.yaml` started as a re-encryption of `headless.yaml` (same
   three keys; the k3s token is the cluster's shared join token).
2. **Password via sops** (done on both). Importing `modules/sops.nix` wires
   `hashedPasswordFile`.
3. **Tailscale** (done on both, via `modules/tailscale.nix`). Both use a
   **tagged, reusable** auth key. `tailscaled-autoconnect` only runs once at
   activation, so if the key was dead at that point, run
   `systemctl restart tailscaled-autoconnect` on the host after fixing it.
   Remove Mint's stale `nuc` machine (`100.91.248.99`) from the tailnet
   admin console.
4. **g8way only:** the Cinnamon desktop, Home Manager, and jumpbox tools
   (`kubectl`, `k9s`, etc.) plus the admin kubeconfig, for watching the
   cluster from the attached monitor. Done, see
   [g8way: desktop and jumpbox](#g8way-desktop-and-jumpbox).

### Phase 3: join k3s over the tailnet

Configured in `modules/k3s-common.nix` (shared), `modules/k3s.nix` (server,
avocado) and `modules/k3s-agent.nix` (g8way, headless, mars):

- **Every node advertises its Tailscale IPv4 as its node-ip** and runs
  flannel's VXLAN over **`tailscale0`** (`--flannel-iface`). Node addresses
  then survive LAN DHCP changes, and pod traffic between nodes is
  WireGuard-encrypted. `tailscale0` is already a trusted firewall interface,
  so no k3s ports need opening for node-to-node traffic.
- **The node-ip is written at start-up, not hardcoded.** An `ExecStartPre`
  waits (up to 120 s, then lets `Restart=always` retry) for `tailscale0`'s
  IPv4 and writes `node-ip: <ip>` to `/run/k3s/node-ip.yaml`, which k3s reads
  via `--config`. Two dead ends ruled this in:
  - `--flannel-iface` alone makes k3s derive the node-ip from the
    interface, but `tailscale0` also has an IPv6 address, and k3s then
    returns `v4,v6`: a dual-stack node in an IPv4-only cluster.
  - A hardcoded `100.x` per host breaks silently after a reinstall, because
    a fresh tailnet registration gets a fresh IP.
- **Tradeoff:** k3s, and therefore every workload, now needs `tailscaled` up
  with an address before it starts. If avocado boots with no internet and
  `tailscale0` never gets its IP, k3s keeps retrying instead of starting on
  the LAN.
- **k3s restarts with tailscaled** (`PartOf=tailscaled.service`). flannel's
  VXLAN device `flannel.1` is created *on* `tailscale0`, and the kernel
  deletes it when `tailscale0` goes away; flannel only recreates it when k3s
  starts. Restarting k3s doesn't touch running pods (`KillMode=process`); on
  avocado the API is briefly unavailable.
- **Agents join `https://avocado:6443`** (MagicDNS; the API cert already
  carries `--tls-san=avocado`) with the shared `k3s/token` from their own
  `secrets/<host>.yaml`.
- **Moving avocado's node-ip** from its LAN address `192.168.165.202` to
  `100.123.72.40` is a live control-plane change. Pods that already exist
  keep flannel's old MTU (1450 vs 1230 over `tailscale0`'s 1280) until
  they're recreated. That only matters for cross-node traffic, which the
  opt-in taint keeps rare.

**Status: done (2026-11-04).** Rollout went: etcd snapshot
(`pre-tailnet-node-ip-avocado-1793787394`) and ZFS snapshots
(`rpool/{var,root}@pre-k3s-tailnet`), then deploy avocado, then deploy
headless and g8way. Afterwards all three nodes were `Ready` on their tailnet
IPs, the agents carried the taint, node-exporter ran on them, and test pods
on each agent resolved cluster DNS and pulled a 560 KB response from Gatus
on avocado (so the VXLAN-over-Tailscale MTU is fine).

:::caution[Changing a k3s server's node-ip needs `--cluster-reset`]
Contrary to
what the k3s source suggested, k3s did **not** rewrite the etcd member's
peer URL by itself. After the switch it looped on `this server is not a
member of the etcd cluster. Found [...=https://192.168.165.202:2380],
expect: ...=https://100.123.72.40:2380`, with the API down (running pods
kept serving through their containerd shims). The fix for a
**single-member** cluster: `systemctl stop k3s`, run the unit's exact
`k3s server ...` command line once with `--cluster-reset` appended (it
keeps all data, rewrites the membership to the current node-ip, backs up
`server/tls`, and exits), then `systemctl start k3s`. Do the same if
avocado's tailnet IP ever changes, e.g. after re-registering it with
Tailscale. Take an etcd snapshot first.
:::

:::caution[A tailscaled restart used to silently break cross-node pod traffic]
The Tailscale 1.104.5 rollout (2026-11-04) restarted tailscaled on every
node *after* k3s was up, which deleted `flannel.1` everywhere. Nodes stayed
`Ready` and every host-network check (node-exporter, Gatus) stayed green,
because only pod-to-pod traffic between nodes broke; it surfaced when the
agents' Vector pods couldn't reach cluster DNS. Fixed by the `PartOf`
above. Symptom check: `ip link show flannel.1` (missing = broken; restart
k3s). `TargetDown` on the agents' Vector pods, which vmagent scrapes over
pod IPs, now alerts on it.
:::

### Phase 4: monitoring

Monitoring for g8way and headless (`k8s/monitoring/`, `modules/monitoring.nix`):

- **Host metrics.** Both import `modules/monitoring.nix`, so their ZFS pool
  health, snapshot coverage and SMART reach VictoriaMetrics through their
  node-exporter like avocado's do. Their `/home` and `/var` are tagged
  `auto-snapshot=true`, so `ZFSSnapshotsMissing`/`Stale` cover them too.
- **headless's disk.** It fails SMART **permanently**, so a plain
  SMART-health alert would page forever. Its serial is acknowledged
  (`systems.monitoring.smart.acknowledgedFailingSerials` in
  `hosts/headless/default.nix`), which `SmartDeviceUnhealthy` skips, while the
  NVMe health-log alerts (`SmartNvmeCriticalWarning`,
  `SmartNvmeMediaErrorsIncreasing`) still page if it gets worse. See
  [Monitoring](/platform/monitoring/#smart-smart-vmrulesyaml).
- **Logs.** Vector tolerates the opt-in taint, so pod logs on the agents are
  shipped to VictoriaLogs too.
- **Uptime.** Gatus probes each agent's node-exporter by MagicDNS name (group
  `nodes`), which flags a dead or unreachable node in ~3 minutes. See
  [Monitoring](/platform/monitoring/#uptime-gatus).
- **Node down.** No new rules needed: the chart's defaults already cover the
  agents (`KubeNodeNotReady`, `KubeNodeUnreachable`, `KubeletDown`, and
  `TargetDown` for their node-exporter), as do the node-exporter rules
  (`NodeSystemdServiceFailed`, filesystem space, ...).

```mermaid
flowchart TB
    subgraph tailnet[Tailnet - node IPs + flannel over tailscale0]
        avocado[avocado - k3s server, embedded etcd, nearly all workloads + PVCs, ServiceLB]
        g8way[g8way - k3s agent + Cinnamon jumpbox]
        headless[headless - k3s agent, tainted, disposable]
        mars[mars - k3s agent, tainted, may hold pinned state]
    end
    g8way -->|joins https://avocado:6443| avocado
    headless -->|joins https://avocado:6443| avocado
    mars -->|joins https://avocado:6443| avocado
    cf[Cloudflare Tunnel] --> avocado
```

*(Current state, since mars joined on 2026-12-23.)*

### mars rollout (2026-12-23)

mars went through the same phases in one day, starting from an Ubuntu 26.04
live USB:

1. **Probe and install.** Probed over root SSH (see
   [mars notes](#mars-notes)), then installed from avocado with
   `--build-on local` and `--kexec-syscall`, since the live USB ran the same
   7.0 kernel that froze g8way. The kexec handover went through. The
   installer fetched ~700 store paths from cache.nixos.org itself and only
   ~70 crossed the LAN, so the whole install took about 13 minutes.
2. **Firmware boot order.** The first reboot didn't reach NixOS. The Dell
   firmware booted the Ventoy stick, and with the stick pulled it fell
   through to HTTPS boot. systemd-boot had registered its EFI entry, but at
   the *end* of `BootOrder`, behind five entries for partitions that no
   longer exist. One boot via F12, then `efibootmgr -o` with the new entry
   and the firmware's own NVMe entry first, fixed it (see
   [Install pitfalls](/platform/deployment/#install-pitfalls)).
3. **sops, Tailscale, k3s.** Its age recipient went into `.sops.yaml` and
   `secrets/mars.yaml` was seeded from `secrets/avocado.yaml` in one pipe
   (see [Secrets](/platform/secrets/#per-host-recipients-and-files)). One
   deploy brought up Tailscale (`100.96.81.3`, tagged) and the k3s agent,
   which registered `Ready` with the opt-in taint. node-exporter and Vector
   started on it. A pod pinned to mars resolved cluster DNS and pulled a
   2 MiB file intact from a pod on avocado, so the overlay and its MTU are
   fine.
4. **Monitoring.** `modules/monitoring.nix` came with the same deploy: its
   pool reports online and SMART healthy (not acknowledged, so every SMART
   alert applies), Vector ships its pod logs, and Gatus probes its
   node-exporter in the `nodes` group like the other agents'.
5. **Unattended reboot test.** With the seven stale entries deleted
   (`efibootmgr -b <n> -B`), the boot list is just systemd-boot, the
   firmware's own NVMe entry and network boot. A `systemctl reboot` came
   back on its own through systemd-boot (`BootCurrent: 000C`, no F12) and
   rejoined k3s, with its DaemonSet pods, `flannel.1` and the battery cap
   all back.

## How scheduling works

Now that the agents have joined, the scheduler could place any pod on any node. One rule
keeps the current setup working unchanged: **the agents are tainted
`rithviknishad.dev/opt-in=true:NoSchedule`**, so nothing lands on them unless
it explicitly opts in. Every existing workload stays on avocado with **no
manifest changes**. That matters because some of them can't run anywhere else:

- **Images that exist only in avocado's containerd.** `zerodha-kite:latest`
  is Nix-built and preloaded via `services.k3s.images`
  (`modules/zerodha-kite.nix`), with no registry behind it. The `:local`
  images (CARE, TeleICU, onvif-console) are imported by the `*-images`
  recipes with `imagePullPolicy: Never`, so on another node they fail with
  `ErrImageNeverPull`.
- **local-path PVCs** are node-pinned to avocado through their PV's node
  affinity, so pods that mount them can only land there anyway.

[Mayfly](/mayfly/overview/)'s throwaway instances stay on avocado too, since Mayfly
adds no toleration, even though every image they use is registry-pulled.
They run under the `mayfly-low` PriorityClass, so when avocado runs short
they're evicted before any real workload. Moving them to the agents is one
toleration in Mayfly's config (`scheduling.tolerations`).

To run something on an agent, give it the toleration plus a nodeSelector:

```yaml
spec:
  tolerations:
    - key: rithviknishad.dev/opt-in
      operator: Exists
      effect: NoSchedule
  nodeSelector:
    kubernetes.io/hostname: headless   # or g8way, mars
```

Only workloads with registry-pulled images belong there, since an agent
can't see the images imported into avocado's containerd. On headless, only
stateless things that are fine to lose along with its disk.

**mars may hold state.** A `local-path` PVC is provisioned on the node its
pod first lands on (`WaitForFirstConsumer`) and stays pinned there, so a
workload pinned to mars keeps its volume on mars's `rpool/var`. That's one
disk with no redundancy: anything that matters there needs its own off-box
backup, like Moments' restic copy. Three live there:
[ps5-watch](/services/ps5-watch/), whose volume can be rebuilt in minutes, and
[Garage](/services/garage/) and [Blip](/services/blip/), whose data can't, so
both are backed up to g8way every night. [Quits](/services/quits/) will be the
fourth, backed up the same way, once it's deployed.

**The other exception is the backup target.** g8way runs restic's
`rest-server` (`k8s/restic/`) with a `local-path-retain` volume on its own
SSD, because the whole point is that the copy is *not* on avocado's stripe.
Losing g8way loses only that copy, never the data it protects. See
[Storage](/platform/storage/#off-box-backups-restic-to-g8way).

What that means for the system pods:

- **ServiceLB stays on avocado.** The `svclb-*` DaemonSets only tolerate the
  control-plane and `CriticalAddonsOnly` taints, so they skip the agents.
  Traefik's 80/443 and Mailpit's hostPorts stay on avocado, where
  `cloudflared` and the tailnet expect them.
- **node-exporter runs everywhere.** It tolerates every `NoSchedule` taint,
  which is how the agents show up in metrics. vmagent scrapes it over the
  tailnet.
- **vector (logs) runs there too**, since phase 4 gave it a toleration for
  the opt-in taint, so agent pods' logs reach VictoriaLogs.
- Taints and labels from `--node-taint`/`--node-label` apply only when a node
  **first registers**. Change them on an existing node with `kubectl taint` /
  `kubectl label`.

## Install and recover

All recipes take `host=` / `addr=` overrides (see
[Deployment](/platform/deployment/#targeting-another-host)). Default is avocado.

:::caution[Installing ERASES the target's disk]
(disko). Run it only with explicit
confirmation.
:::

```sh
just host=g8way eval                                  # evaluate locally, no build
just host=<host> addr=<lan-ip> install              # recipe form (builds on the target)
```

- The actual installs ran nixos-anywhere directly from avocado with
  `--build-on local`, not `just install`, which builds on the target. g8way
  also needed `--kexec-extra-flags "--kexec-syscall"`. See
  [Deployment](/platform/deployment/#install-pitfalls) for the full command.
- The installer connects as `root@<addr>`, so root on the source OS must
  accept your key. Otherwise run nixos-anywhere as your user with `--sudo`.
- Prefer the LAN IP over `.local` names (find it by MAC, above).

Day-2 deploys build on avocado and push the result. See
[Deployment](/platform/deployment/#deploying-to-the-agents):

```sh
# from avocado
NIX_SSHOPTS="-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ControlPath=none" \
  nixos-rebuild switch --flake .#headless --target-host root@192.168.165.200
```

:::note[SSH ControlMaster bug when running from avocado]
avocado's Home Manager
SSH config enables `ControlMaster`. Connections can fail with
`mm_send_fd: sendmsg: Message too long`. Disable multiplexing with
`-o ControlPath=none`. See
[Deployment](/platform/deployment/#ssh-controlmaster-bug-on-avocado) for how that
applies to each recipe.
:::

**Recovery.**

- **headless dies:** replace the disk, reinstall with the commands above, and
  rejoin. Nothing to restore. Remove the dead node from the cluster
  (`kubectl delete node headless`) if it won't come back under the same name.
- **Any reinstall changes the SSH host key, and with it the host's age
  recipient.** Re-run `ssh-keyscan ... | ssh-to-age`, update the anchor in
  `.sops.yaml`, and `sops updatekeys secrets/<hostname>.yaml` *before*
  deploying the sops layer. Otherwise activation can't decrypt the password
  or Tailscale key. For g8way, also `sops updatekeys secrets/ssh_id_ed25519`
  (Home Manager's SSH key).
- **g8way dies:** same, but its `/home` (jumpbox user data) is lost with the
  disk. Keep anything important elsewhere.
- **mars dies:** same as headless, except that the volumes of any workloads
  pinned to it die with the disk: restore those from their own off-box
  backups. After a reinstall, check that the firmware boots the new systemd-boot
  entry first ([Install pitfalls](/platform/deployment/#install-pitfalls)).
- **Box unreachable by name:** find its IP by MAC, then use `addr=<ip>`.

## Risks

- **g8way holds the keys to everything.** It has cluster-admin
  (`kubeconfig`) and the personal SSH key (root on every host, GitHub) at
  rest, behind a desktop login on the LAN. If it's lost or compromised,
  rotate both (see [Secrets](/platform/secrets/#how-the-box-consumes-secrets)).
- **headless's SSD is worn out** (SMART FAILED). Expect it to die. That's why
  it runs nothing stateful.
- **Every host has single-disk or striped storage, no redundancy.** g8way,
  headless and mars each have one disk; avocado's pool is a stripe across two. Any
  disk failure loses that host's whole pool, OS included.
- **avocado is still a single point of failure.** It's the only k3s server
  (embedded etcd with one member) and holds every PVC but the backup
  target's. The agents add compute and one backup copy, not resilience. If
  avocado is down, the cluster is down.
- **Tailnet dependency (after phase 3).** Node traffic and flannel ride
  Tailscale, so a Tailscale outage on a node takes it out of the cluster.
