#
# Claude Code — Anthropic's terminal coding agent (unfree), on every host.
#
# Installed system-wide rather than via Home Manager because headless runs no
# Home Manager (it can't decrypt the personal SSH key modules/home-manager.nix
# pulls in, and doesn't want the GUI apps). Config goes through Claude Code's
# *managed* (system policy) files under /etc/claude-code, which every user's
# `claude` reads and which take precedence over ~/.claude:
#   - managed-settings.json: guardrails + env, can't be loosened per user.
#   - CLAUDE.md: managed memory, loaded into every session on the host.
# ~/.claude/settings.json stays a normal writable file, so `/model`,
# `/permissions` "always allow", etc. keep working (Home Manager's
# programs.claude-code would make it a read-only store symlink).
#
# Login is per-host, interactive and NOT declarative: run `claude` once and
# `/login` (see docs/src/content/docs/platform/claude-code.md). Credentials land in ~/.claude.
#
{
  config,
  pkgs,
  lib,
  ...
}:
let
  hostName = config.networking.hostName;

  # The newer of nixpkgs' claude-code and our own pin (pkgs/claude-code, bumped
  # with `just claude-code-update`). nixpkgs lags upstream by however old our
  # flake.lock is, and a stale CLI gets new models gated off.
  pinned = pkgs.callPackage ../pkgs/claude-code { };
  claude-code =
    if lib.versionAtLeast pkgs.claude-code.version pinned.version then pkgs.claude-code else pinned;
in
{
  # Self-updating is disabled by the wrapper (the store is read-only); upgrades
  # come with `just claude-code-update` + deploy.
  environment.systemPackages = [ claude-code ];

  environment.etc."claude-code/managed-settings.json".text = builtins.toJSON {
    "$schema" = "https://json.schemastore.org/claude-code-settings.json";

    # Error reporting (Sentry) off, in line with the Firefox/Zed modules. Usage
    # telemetry stays ON on purpose: Claude Code gates Remote Control
    # (`claude remote-control`) on GrowthBook feature-flag evaluation, and
    # DISABLE_TELEMETRY, DO_NOT_TRACK and CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC
    # each switch that off ("Remote Control requires feature-flag evaluation").
    # Being managed settings, a user can't unset them, so none of those may go
    # here while Remote Control is wanted.
    env = {
      DISABLE_ERROR_REPORTING = "1";
    };

    # Enforce AGENTS.md golden rule #3 (never expose plaintext secrets) on the
    # agent itself. A guardrail, not a security boundary: Read() rules cover
    # Claude's file tools, and the Bash rules only catch the obvious commands.
    # `//` = absolute path, `~/` = home (Claude Code permission-rule syntax).
    permissions.deny = [
      # sops-nix decrypted secrets (incl. the personal SSH key); /run/secrets
      # is a symlink into /run/secrets.d, so deny both.
      "Read(//run/secrets/**)"
      "Read(//run/secrets.d/**)"
      # age private keys: avocado's host key and the admin key location.
      "Read(//var/lib/sops-nix/**)"
      "Read(~/.config/sops/age/**)"
      # Decrypting repo secrets to stdout.
      "Bash(sops -d:*)"
      "Bash(sops --decrypt:*)"
      "Bash(sops decrypt:*)"
    ];
  };

  environment.etc."claude-code/CLAUDE.md".text = ''
    # Host: ${hostName}

    This machine is NixOS, managed declaratively by the `systems.nix` flake
    (checked out at `~/systems.nix` where present). The cluster has four
    nodes: `avocado` (k3s server, runs every workload, holds nearly all
    PVCs), `g8way` (k3s agent + Cinnamon jumpbox), `headless` (disposable
    k3s agent on a worn-out SSD) and `mars` (k3s agent that may hold the
    volumes of workloads pinned to it).

    - The repo is the source of truth. Don't make imperative changes
      (`nix-env -i`, editing `/etc`, `kubectl edit`, ad-hoc systemd units);
      change the repo instead. Inside it, follow its `AGENTS.md`.
    - Never print, copy or log decrypted secrets (`/run/secrets`, sops files,
      kubeconfigs, age keys).
    - Ask before anything live-impacting or destructive: deploys
      (`just deploy`, `nixos-rebuild switch`), reboots, ZFS pool/dataset
      changes, deleting k8s resources, `just update`.
  '';
}
