---
title: "Claude Code"
description: "Claude Code (Anthropic's terminal coding agent, unfree) is installed on all four nodes: avocado, g8way, headless and mars. One host-agnostic module does it: modules/claude-code.nix, imported by each host."
sidebar:
  order: 12
---

[Claude Code](https://docs.anthropic.com/en/docs/claude-code) (Anthropic's
terminal coding agent, unfree) is installed on **all four nodes**: avocado,
g8way, headless and mars. One host-agnostic module does it:
`modules/claude-code.nix`, imported by each host.

## Why a NixOS module, not Home Manager

It used to be a Home Manager app (`home/rithviknishad/apps/claude-code`), which
only reached avocado and g8way. It moved to the system level because:

- **headless and mars run no Home Manager.** `modules/home-manager.nix` pulls
  in the personal SSH key, which they can't (and shouldn't) decrypt, plus the
  GUI apps.
- **Settings stay writable.** Home Manager's `programs.claude-code` turns
  `~/.claude/settings.json` into a read-only store symlink, which breaks
  `/model`, `/permissions` "always allow", and so on. The module uses Claude
  Code's **managed** (system policy) files instead, and leaves `~/.claude`
  alone.
- **Per-host context.** A NixOS module can put `networking.hostName` into the
  memory file. A standalone Home Manager config can't.

## What the module sets

| Path | What it is |
|---|---|
| `claude` in `environment.systemPackages` | the newer of nixpkgs' `claude-code` and our own pin in `pkgs/claude-code` (see [Updating](#updating)). The wrapper sets `DISABLE_AUTOUPDATER=1`, because the store is read-only. |
| `/etc/claude-code/managed-settings.json` | managed settings, highest precedence, and a user can't loosen them |
| `/etc/claude-code/CLAUDE.md` | managed memory, loaded into every session on the host |

**Managed settings:**

- `env`: `DISABLE_ERROR_REPORTING=1` (no Sentry crash reports), in line with
  the Firefox and Zed modules. Usage telemetry is deliberately **left on**:
  see [Remote Control](#remote-control).
- `permissions.deny`: keeps the agent away from plaintext secrets
  ([AGENTS.md]({{brand.repo}}/blob/main/AGENTS.md)
  golden rule #3). It blocks:
  - `Read` of `/run/secrets` and `/run/secrets.d` (sops-nix output, which
    includes the personal SSH key)
  - `Read` of `/var/lib/sops-nix` and `~/.config/sops/age` (age private keys)
  - `sops -d`, `sops --decrypt` and `sops decrypt` in Bash

  This is a **guardrail, not a security boundary**. `Read()` rules cover
  Claude's file tools, and the Bash rules only catch the obvious commands.

**Managed memory** names the host and its role in the cluster. It tells the
agent three things:

- the repo is the source of truth, so no imperative changes;
- never print secrets;
- ask before deploys, reboots, ZFS changes, k8s deletions and `just update`.

Inside `{{brand.repoDir}}`, the repo's own `CLAUDE.md` → `AGENTS.md` applies on top.

Your own preferences (model, theme, extra allow rules, MCP servers) go in
`~/.claude/settings.json`, `~/.claude.json` or `claude mcp add --scope user`
as usual. Anything you set there that conflicts with the managed file loses.

## Updating

Claude Code ships often, and new models are gated on a recent CLI. A stale
binary shows the model as disabled and asks you to update. nixpkgs' package
lags by however old `flake.lock` is: in 2026-11, the pin still shipped
2.1.177 from June, which predates Opus 5.5. The self-updater can't help
either, because the binary lives in the read-only Nix store.

So the version is pinned **in the repo**, independent of nixpkgs:

- `pkgs/claude-code/manifest.json` is the vendored upstream release manifest
  from `downloads.claude.ai`: version plus a sha256 per platform.
- `pkgs/claude-code/default.nix` builds the official binary from it. It mirrors
  nixpkgs' recipe and runs `claude --version` as an install check.
- `modules/claude-code.nix` installs whichever of nixpkgs' and ours is
  **newer**. After a `just update nixpkgs` overtakes the pin, the pin is dead
  weight until the next bump.

To update (no `flake.lock` change, nothing else on the boxes moves):

```sh
just claude-code-update            # `latest` channel; or `stable`, or e.g. 2.1.331
just eval                          # + host=g8way / headless / mars
just deploy                        # avocado; workers as in Deployment
```

Then `claude --version` on each host. If the install check fails, upstream
probably changed the binary format (newer nixpkgs already fetches
zstd-compressed binaries via `manifest.zst.json`), and `pkgs/claude-code` needs
the same change.

## Login (one-time, per host)

Authentication is **not declarative**. Each host needs one interactive login,
and the credentials land in `~/.claude/` on that host:

```sh
ssh rithviknishad@<host>    # avocado / g8way / headless / mars
claude                      # first run: pick a theme, then /login
```

None of the boxes has a browser you'd use, so choose the Claude account
option. Open the printed URL on your laptop, then paste the code back into the
terminal. Check it with `/status`.

:::note
headless is **disposable** (worn-out SSD, see [Cluster nodes](/platform/fleet/)).
A reinstall wipes `~/.claude`, so just log in again.
:::

## Verify

```sh
ssh rithviknishad@<host> 'claude --version; cat /etc/claude-code/managed-settings.json'
```

Inside a session, `/status` shows the account and the settings sources
(managed included), and `/memory` lists the managed `CLAUDE.md`.

## Remote Control

`claude remote-control` (or `/remote-control` inside a session) lets you
drive a session on the box from claude.ai or the Claude app. It needs a
claude.ai login (see [Login](#login-one-time-per-host)), not an API key or a
`claude setup-token` token.

Remote Control eligibility is a **GrowthBook feature flag**, and Claude Code
skips feature-flag evaluation whenever `DISABLE_TELEMETRY`, `DO_NOT_TRACK` or
`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` is set. You then get:

```text
Error: Remote Control requires feature-flag evaluation, which is disabled
because DISABLE_TELEMETRY is set. ...
```

So the managed settings **must not set any of those three**. That's why
telemetry stays on and only error reporting is off. Managed `env` beats the
user's shell and `~/.claude/settings.json`, so once a managed file sets one of
them, a user can't unset it. If you see the error after a deploy, check that
none of the three is in your shell (`env | grep -E 'TELEMETRY|DO_NOT_TRACK|NONESSENTIAL'`).

### Always-on Remote Control

On **avocado**, `modules/claude-remote-control.nix` keeps
`claude remote-control` running as a systemd service in `{{brand.repoDir}}`.
claude.ai, the Claude app and Claude Desktop on the Mac can then start and
drive sessions on the box at any time, with no terminal left open. avocado
is the natural home for it: it holds the repo, the cluster's admin
kubeconfig, and the root SSH that deploys the agents (see
[Deploying to the agents](/platform/deployment/#deploying-to-the-agents)).
One agent there can manage the whole fleet. The other hosts don't run it,
because two agents racing on one repo and one cluster is worse than one.

What the unit does, and why:

| Setting | Why |
|---|---|
| system unit, `User=rithviknishad` | starts at boot with no login and no linger. A Home Manager user unit would also land on g8way, which shares the profile |
| `direnv exec {{brand.repoDir}} claude remote-control` | every session gets the repo's dev shell (`just`, `sops`, `kubectl`, `helmfile`, ...), as in a terminal `cd`'d into the checkout. nix-direnv falls back to the last good environment when the flake stops evaluating, so a broken commit doesn't take down the agent you'd fix it with |
| `PATH`: `/run/wrappers`, the Home Manager profile, the system profile | what a login shell has. Each session's Bash tool also sources `~/.zshrc` |
| `restartIfChanged = false` | sessions run **inside** the unit. A session running `just deploy` would otherwise kill itself mid-activation when the switch restarted the unit. A changed unit waits for a deliberate restart or the next reboot |
| `claude` via `/run/current-system/sw/bin` | not a store path, so a restart after `just claude-code-update` and a deploy picks up the new binary |
| `Restart=always`, every 30 s | also covers a lapsed login: it keeps retrying (visibly, in the journal) until someone runs `/login` again |

Spawn mode is the default, `same-dir`: every session shares the one
checkout. That suits one or two sessions at a time. Concurrent sessions can
pick up each other's uncommitted edits, so commit each change on its own (as
[AGENTS.md]({{brand.repo}}/blob/main/AGENTS.md) already asks).

**One-time setup** (interactive, as the user, before the first deploy that
enables it; both are already done on avocado):

```sh
ssh rithviknishad@avocado
cd {{brand.repoDir}}
direnv allow    # direnv refuses to load an .envrc it hasn't been allowed
claude          # /login, and accept the folder trust prompt, then /exit
```

A terminal-less server can't ask either question itself. If `.envrc`
changes, direnv blocks it again until it's re-allowed. The unit then
crash-loops with `direnv: error ... is blocked`.

**Operating it** (from the Mac):

```sh
just logs claude-remote-control                           # follow its journal
ssh root@avocado systemctl status claude-remote-control
ssh root@avocado systemctl restart claude-remote-control  # ends every live session
```

Restart after a Claude Code bump or a change to the module; a deploy alone
won't do it. Do it from **outside** a session: every Remote Control session,
including the one asking, runs in the unit and dies with it. Stop any
`claude remote-control` you started by hand in a terminal, or the box
registers twice.

:::caution[What this exposes]
Anyone signed in to the Claude account can run commands on avocado as
`rithviknishad`, who has root SSH to every node and the cluster-admin
kubeconfig. The guardrails are the [managed deny rules](#what-the-module-sets),
the permission prompts, and AGENTS.md's "ask before live-impacting actions".
Keep the account behind 2FA, and don't start the unit with
`--permission-mode bypassPermissions`.
:::

## MCP servers

The cluster's own MCP servers ([Settle Up](/services/settle-up-mcp/),
[Zerodha Kite](/services/zerodha-kite/), [Mayfly](/mayfly/overview/)) are **not** pre-wired,
because their bearer tokens are secrets. Add them per host with
`claude mcp add ... --scope user`, as described on their pages. For Mayfly,
`just mayfly-mcp-add` does it with the bootstrap token; prefer a personal
token from its portal afterwards, or install the Mayfly plugin, which brings
the server and an agent skill together.
