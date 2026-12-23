---
title: "Field notes"
description: "Incidents, near misses and gotchas, each in a line, linked to the page that explains it and what changed because of it."
sidebar:
  label: "Incidents and gotchas"
  order: 1
---

Things that went wrong, or nearly did, and the rule each one left behind.
Every entry links to the page where the full story and the fix live, so
the story is told in one place. Add new entries at the top of their table.

## Incidents

| When | What happened | What changed |
|---|---|---|
| 2026-12-23 | After installing mars, its Dell firmware booted the USB stick, then HTTPS boot: systemd-boot's new EFI entry sat at the end of `BootOrder`. | Check `efibootmgr` after an install and put the new entry first. [Install pitfalls](/platform/deployment/#install-pitfalls) |
| 2026-12-23 | The first run of Mayfly's audit-log backup was refused by the network policy before it admitted the pod, took that for "no database yet" and succeeded without a dump. | The job waits for Postgres and fails if it can't reach it. [The fence](/mayfly/fence/) |
| 2026-12-17 | A Mayfly instance's snapshot Job ran `psql` before the network policy admitted its pod, failed every attempt, and the instance was marked failed. | Everything an instance runs retries its first connection. [The fence](/mayfly/fence/) |
| 2026-12-17 | Looking up a brand-new instance name a moment too early cached NXDOMAIN on avocado's resolver, so the instance was unreachable for a while. | Mayfly reports ready only once Cloudflare's own nameservers serve the name. [Mayfly troubleshooting](/mayfly/operating/#troubleshooting) |
| 2026-11-04 | Moving the k3s server's node IP onto the tailnet needed a one-off `--cluster-reset`. | Documented with the rollout. [Joining k3s over the tailnet](/platform/fleet/#phase-3-join-k3s-over-the-tailnet) |
| 2026-11-04 | Installing g8way, nixos-anywhere's kexec froze the NUC; only a power cycle got it back. The disk was untouched. | Installs on that hardware use `--kexec-syscall`. [Install pitfalls](/platform/deployment/#install-pitfalls) |
| 2026-08-31 | Deleting the `care` namespace to stop a runaway scale-up also deleted its PVCs, backups included. | Backups use the `local-path-retain` class, and Mayfly's reaper is fenced away from `care`. [The backup PVC must outlive its namespace](/services/care/#the-backup-pvc-must-outlive-its-namespace) |

## Gotchas worth knowing before they bite

| Area | Gotcha | Where |
|---|---|---|
| GitHub | A private GitHub App lets only its owner sign in. Everyone else gets GitHub's 404, even when Mayfly's allowlist includes them. | [Operating Mayfly](/mayfly/operating/#setup-and-deploy) |
| k3s | A new pod's traffic is rejected for about a second, until kube-router adds it to the policy allow-lists. It looks like "connection refused". | [The fence](/mayfly/fence/) |
| k3s | A tailscaled restart used to break cross-node pod traffic silently; k3s now restarts with it. | [The fleet](/platform/fleet/#phase-3-join-k3s-over-the-tailnet) |
| Cloudflare | `Error 1033` on every public host means `cloudflared` isn't running on avocado. | [Networking](/platform/networking/#troubleshooting-cloudflare-error-1033) |
| Cloudflare | Bot protection silently blocks server-to-server POSTs, such as ABDM's callbacks. | [CARE gotchas](/services/care/#gotchas) |
| Cloudflare | Python's default user agent gets a 403; scripts reading the pulse send their own. | [Pulse](/platform/pulse/#operating-it) |
| Raspberry Pi | Raspberry Pi OS boots with the memory cgroup off, so systemd memory limits are silently ignored. | [CARE box gotchas](/services/care-box/#gotchas) |
| Hardware | headless's NVMe reports SMART FAILED at 103% of rated endurance, so it holds no state. | [headless notes](/platform/fleet/#headless-notes) |
| Storage | avocado's ZFS pool stripes two disks with no redundancy: losing either loses everything. | [Storage](/platform/storage/) |
| Cameras | ONVIF cameras have quirks of their own. | [ONVIF console gotchas](/services/onvif-console/#gotchas) |
| App gallery | Tiles that don't show up, and why. | [App gallery troubleshooting](/services/apps/#troubleshooting) |
