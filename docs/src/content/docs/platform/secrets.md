---
title: "Secrets: sops-nix"
description: "Every secret in this repo is committed encrypted with sops + age, and decrypted only where it's needed. Nothing sensitive ever lands in the repo (or in CI logs) as plaintext."
sidebar:
  label: "Secrets"
  order: 6
---

Every secret in this repo is committed **encrypted** with
[sops](https://github.com/getsops/sops) +
[age](https://github.com/FiloSottile/age), and decrypted only where it's needed.
Nothing sensitive ever lands in the repo (or in CI logs) as plaintext.

## The recipients

Defined in `.sops.yaml`. Each secret is encrypted to one or more **age
recipients**:

| Anchor | Key lives at | Role |
|---|---|---|
| `admin` | `~/.config/sops/age/keys.txt` (the Mac) | edit secrets locally |
| `avocado` | `/var/lib/sops-nix/key.txt` (the box) | decrypt at activation/boot |
| `headless` | derived from `/etc/ssh/ssh_host_ed25519_key` on headless | decrypt `secrets/headless.yaml` only |
| `g8way` | derived from `/etc/ssh/ssh_host_ed25519_key` on g8way | decrypt `secrets/g8way.yaml` + `secrets/ssh_id_ed25519` |
| `mars` | derived from `/etc/ssh/ssh_host_ed25519_key` on mars | decrypt `secrets/mars.yaml` only |

avocado's key is provisioned **out-of-band**, and it is never in the repo.
That's the whole point: the encrypted files are safe to commit because only the
box (or you) holds a key that can open them. The newer hosts use their SSH host
key instead (see [Per-host recipients and files](#per-host-recipients-and-files)).

## Which file is encrypted to whom

`creation_rules` in `.sops.yaml` map each path to its recipients:

| File | Recipients | Contents |
|---|---|---|
| `secrets/avocado.yaml` | admin + avocado | user password hash, Tailscale auth key, k3s token |
| `secrets/headless.yaml` | admin + headless | user password hash, Tailscale auth key, k3s join token |
| `secrets/g8way.yaml` | admin + g8way | user password hash, Tailscale auth key, k3s join token, `kubeconfig` (cluster admin kubeconfig for the [jumpbox](/platform/fleet/#g8way-desktop-and-jumpbox)) |
| `secrets/mars.yaml` | admin + mars | user password hash, Tailscale auth key, k3s join token |
| `secrets/ssh_id_ed25519` | admin + avocado + g8way | user's SSH private key (binary) |
| `secrets/cloudflared_credentials.json` | admin + avocado | tunnel credentials (binary) |
| `secrets/monitoring.enc.yaml` | admin + avocado | Grafana admin password, ntfy token |
| `secrets/care.enc.yaml` | admin + avocado | CARE k8s Secret: Django key, JWKS, Postgres, VersityGW root (`BUCKET_KEY`/`BUCKET_SECRET`), ABDM client id/secret |
| `secrets/care-teleicu.enc.yaml` | admin + avocado | TeleICU gateway k8s Secret: Django key, gateway JWKS, Postgres + S3 credentials |
| `secrets/kite.enc.yaml` | admin + avocado | Kite k8s Secret: JWT + encrypt keys, GitHub OAuth app id/secret, break-glass password |
| `settle-up-mcp.enc.yaml` | admin + avocado | Settle Up MCP k8s Secret: account email + password, live Firebase Web API key, MCP bearer token |
| `secrets/mailpit.enc.yaml` | admin + avocado | Mailpit k8s Secret: SMTP (`smtp-auth`) and web-inbox (`ui-auth`) password files |
| `secrets/moments.enc.yaml` | admin + avocado | [Moments](/services/moments/) k8s Secret: Postgres password, plus the backup Job's `RESTIC_REPOSITORY` (rest-server credentials) and `RESTIC_PASSWORD`, the backups' encryption key |
| `secrets/care-analytics.enc.yaml` | admin + avocado | `care-analytics` k8s Secret (namespace `care`): `metabase_ro`'s password, which the sync CronJob sets on the care Postgres ([Metabase](/services/metabase/#what-it-can-read)) |
| `secrets/metabase.enc.yaml` | admin + avocado | [Metabase](/services/metabase/) k8s Secret: app-db password, `MB_ENCRYPTION_SECRET_KEY`, first admin's login, `metabase_ro`'s password |
| `secrets/garage.enc.yaml` | admin + avocado | [Garage](/services/garage/) k8s Secret: session key, the Claude API key that reads photos, plus the backup Job's `RESTIC_REPOSITORY` and `RESTIC_PASSWORD`, the backups' encryption key |
| `secrets/blip.enc.yaml` | admin + avocado | [Blip](/services/blip/), two k8s Secrets: `blip-secrets` (Postgres password, session key, the Claude and ElevenLabs API keys) and `blip-backup` (`RESTIC_REPOSITORY` and `RESTIC_PASSWORD`, the backups' encryption key), apart so the API never holds the latter |
| `secrets/quits.enc.yaml` (created by `just quits-secrets`) | admin + avocado | [Quits](/services/quits/) k8s Secret: session key, a copy of Garage's Claude API key, plus the backup Job's `RESTIC_REPOSITORY` and `RESTIC_PASSWORD`, the backups' encryption key |
| `secrets/ps5-watch.enc.yaml` | admin + avocado | [ps5-watch](/services/ps5-watch/) k8s Secret: the ID of the camera stream it reads |
| `secrets/restic.enc.yaml` | admin + avocado | restic [rest-server](/platform/storage/#off-box-backups-restic-to-g8way) k8s Secret: the htpasswd file, one bcrypt line per backup client |
| `secrets/mayfly.enc.yaml` | admin + avocado | [Mayfly](/mayfly/overview/) k8s Secret: bootstrap MCP token, portal session key, Cloudflare DNS token + zone ID, GitHub OAuth app id/secret |
| `secrets/care-box.enc.env` | admin + avocado | [CARE in a box](/services/care-box/) on lumine (dotenv): Django key, JWKS, VersityGW root, ABDM client id/secret, Mailpit password, `BOX_ADMIN_PASSWORD` |
| `secrets/lumine-cloudflared.json` | admin + avocado | lumine's own tunnel credentials (binary) |
| `secrets/care-box-backup_ed25519` | admin + avocado | SSH key avocado pulls care-box backups with (binary; locked to a forced command on the Pi) |

lumine (the Pi) is deliberately **not** a recipient of its own secrets.
avocado or the Mac decrypts them and streams the plaintext over SSH into
root-only files on the box (`just box-secrets-render`), so nothing on the Pi
can open anything in `secrets/`.

**Not in sops, on purpose:** credentials that only guard disposable data are
generated in-cluster by their deploy recipe, kept on later deploys, and
never printed: [Mayfly](/mayfly/overview/)'s `mayfly-postgres` (the
shared Postgres's superuser password). Mayfly's per-instance secrets (Django
key, JWKS, database role passwords) are generated by Mayfly itself into each
instance's namespace and die with it.

## How the box consumes secrets

```mermaid
flowchart LR
    file[(secrets/hostname.yaml - encrypted)]
    key[host age key - avocado: key.txt, others: SSH host key]
    file -->|sops-nix at activation| dec{decrypt}
    key --> dec
    dec --> pw[run-secrets: user hashed-password]
    dec --> ts[tailscale auth-key]
    dec --> k3s[k3s token]
    dec --> ssh[rithviknishad ssh key - 0600, own file, Home Manager hosts only]
    dec --> kc[g8way only: kubeconfig - 0400, via KUBECONFIG]
```

`modules/sops.nix` is **host-agnostic**. It sets
`secrets/<networking.hostName>.yaml` as the default source, and each host
chooses how it decrypts. avocado sets `sops.age.keyFile =
/var/lib/sops-nix/key.txt` in `hosts/avocado/default.nix`. Every other host
keeps sops-nix's default, the age identity derived from its SSH host key. The
module then declares:

- **`users/rithviknishad/hashed-password`** — marked `neededForUsers` so it is
  decrypted early enough to create the account (before normal `/run/secrets` is
  mounted). Wired into the user via `hashedPasswordFile`. That wiring lives
  **here in `modules/sops.nix`**, not in `users/rithviknishad.nix`, so a host
  can import the user before it has a sops key (a fresh nixos-anywhere
  install). Such a host gets an SSH-key-only account, and root's key does the
  admin work until sops is layered on.

The user's SSH private key, **`rithviknishad/ssh_id_ed25519`**, is declared in
`modules/home-manager.nix`, next to its only consumer, the Home Manager
[ssh module](/platform/home-manager/#ssh-client-ssh). It's its own binary sops file,
decrypted to `/run/secrets/...` owned by the user (mode `0600`). A host only
needs to be a recipient of `secrets/ssh_id_ed25519` once it runs Home Manager:
today that's avocado and g8way, not headless or mars.

:::caution[The personal SSH key lives on g8way too]
Home Manager on the jumpbox
needs it (`git` over SSH, hopping to other hosts), so g8way became a
recipient. That's a real tradeoff: anyone who gets root on g8way, or its
SSH host key, or its disk, gets the key, and with it everything it opens
(GitHub, every host's root). If g8way is ever lost or compromised, rotate
the key, drop `*g8way` from the `secrets/ssh_id_ed25519` rule, and
`sops updatekeys` the file.
:::

The jumpbox's **`kubeconfig`** (cluster-admin credentials for avocado's k3s,
`server: https://avocado:6443`) is declared in `modules/jumpbox.nix` and read
from the host's own file. It was added with `sops set --value-file`, the value
staged in `/dev/shm` and shredded, so it never touched the repo tree in
plaintext. It's cluster-admin, so the same compromise caveat applies; if the
k3s client cert is rotated, re-run that step.

Other modules declare the secrets they need the same way:
`tailscale/auth-key` ([tailscale.nix](/platform/networking/)), `k3s/token`
([k3s.nix](/platform/kubernetes/)), `kubeconfig`
([jumpbox.nix](/platform/nix-modules/#jumpboxnix--cluster-tools--kubeconfig)), and
`cloudflared/credentials` ([cloudflared.nix](/platform/networking/)).

## Editing secrets

Always work inside `nix develop` (it sets `SOPS_AGE_KEY_FILE`). The `justfile`
wraps the common operations:

```sh
just secrets            # edit secrets/avocado.yaml
just secrets-show       # print decrypted (mind your screen)
just secrets-rekey      # re-encrypt after changing recipients in .sops.yaml
just passwd             # generate a SHA-512 hash to paste in (mkpasswd -m sha-512)
```

There is also a parallel set of recipes for the helm values secret
(`just mon-secrets*`).

**On avocado without a personal age key**, `sops` can still read what is
encrypted to avocado, with the host's own key. `sudo` resets `PATH`, so `sops`
goes in by its full path:

```sh
sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt "$(command -v sops)" secrets/<name>.enc.yaml   # edit
just _sops-decrypt secrets/<name>.enc.yaml | KUBECONFIG=~/.kube/avocado kubectl apply -f -          # apply
```

`_sops-decrypt` tries your own key first and falls back to that. The
[Quits](/services/quits/) recipes, `just restic-secrets` and `just
restic-deploy` do this by themselves; the other `*-deploy` recipes still need a
personal key. It prints the secret, so always pipe it.

## Per-host recipients and files

Each host other than avocado decrypts with its **SSH host key**. There's
nothing to provision, but adding a host takes a few steps:

1. **Derive the recipient** once the host is installed:
   ```sh
   ssh-keyscan -t ed25519 <lan-ip> | ssh-to-age
   ```
2. **Add it to `.sops.yaml`** as an anchor, with a `creation_rule` for
   `secrets/<hostname>.yaml` that lists only `admin` + that host.
3. **Create the file** with just what the node needs: password hash, Tailscale
   auth key, k3s join token. headless's was seeded from `secrets/avocado.yaml`
   by decrypting into a tmpfs and re-encrypting, so no plaintext touched the
   repo tree. mars's (2026-12-23) went through a pipe instead, so the
   plaintext never touched a disk at all. Run it on avocado, whose host key
   can read `secrets/avocado.yaml`, inside the dev shell (that's where
   `sops` is), after `sudo -v` so the password prompt doesn't land
   mid-pipe. `--filename-override` picks the new file's creation rule, so the
   result is encrypted to admin + the new host only:
   ```sh
   sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt "$(command -v sops)" decrypt --output-type json secrets/avocado.yaml \
     | python3 -c 'import json,sys; d=json.load(sys.stdin); json.dump({"users":{"rithviknishad":{"hashed-password":d["users"]["rithviknishad"]["hashed-password"]}},"tailscale":{"auth-key":d["tailscale"]["auth-key"]},"k3s":{"token":d["k3s"]["token"]}},sys.stdout)' \
     | sops encrypt --filename-override secrets/<host>.yaml --input-type json --output-type yaml /dev/stdin > secrets/<host>.yaml.tmp \
     && mv secrets/<host>.yaml.tmp secrets/<host>.yaml
   ```
4. Rekey existing files with `sops updatekeys secrets/<hostname>.yaml` when a
   recipient changes. `just secrets-rekey` only covers `secrets/avocado.yaml`.

No host is a recipient of another host's file. The new nodes can't read
`secrets/avocado.yaml`, which matters most for headless, a disposable laptop
whose disk may end up in a bin.

:::caution[A reinstall regenerates the SSH host key]
, so the host's age recipient
changes. Update its anchor in `.sops.yaml` and rekey its file *before*
deploying, or activation can't decrypt the password and Tailscale key.
:::

Current state:

| Host | Recipient in `.sops.yaml` | File |
|---|---|---|
| avocado | `avocado` (dedicated `key.txt`) | `secrets/avocado.yaml` |
| headless | `headless` (`age1c7p5g050...`) | `secrets/headless.yaml` |
| g8way | `g8way` (`age180mjswuz...`) | `secrets/g8way.yaml`, plus `secrets/ssh_id_ed25519` (Home Manager) |
| mars | `mars` (`age149a0qdgl...`) | `secrets/mars.yaml` |

### Tailscale auth keys

All four files carry the **same tagged, reusable** `tailscale/auth-key`
(tagged nodes' keys don't expire; see `modules/tailscale.nix`). The key is
only used to (re-)join, e.g. after a reinstall or if a node is removed from
the tailnet, so a revoked key is harmless until then. That's exactly when it
bites: an earlier key had silently been deleted on the Tailscale side, and
headless's first join failed with `invalid key: API key does not exist`. When
rotating it, update every host's file, redeploy, then run
`systemctl restart tailscaled-autoconnect` on any host that isn't connected,
because autoconnect doesn't retry on its own.

## Deploy-time decryption (helm stacks)

The Grafana admin password is **not** read by the box. Instead
`just mon-deploy` decrypts `secrets/monitoring.enc.yaml` into the gitignored
`k8s/monitoring/values-secret.yaml` on the admin machine, right before
`helmfile sync`, and it's never committed. See [Monitoring](/platform/monitoring/).

It's a helm **values fragment** rather than a k8s Secret manifest, because helm
needs a file on disk rather than a stream — which is why it gets a gitignore
entry while every other workload pipes its decrypted Secret straight into
`kubectl`.
