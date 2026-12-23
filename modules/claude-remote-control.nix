#
# Claude Code Remote Control as an always-on service: `claude remote-control`
# running in the repo checkout, so claude.ai, the Claude app and Claude Desktop
# on the Mac can start and drive sessions here at any time, with no terminal
# left open. avocado only: it holds the repo, the cluster's admin kubeconfig
# and root SSH to the workers, so one agent here manages the whole fleet (and
# two agents racing on one repo and one cluster is worse than one).
#
# Needs modules/claude-code.nix (the binary and its managed guardrails), plus
# two one-time, interactive steps as the user in the checkout, which a
# terminal-less server can't do itself: `claude` + `/login` (which also
# records the folder trust) and `direnv allow`. See
# docs/src/content/docs/platform/claude-code.md "Always-on Remote Control".
#
{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = "rithviknishad";
  repoDir = "/home/${user}/systems.nix";
in
{
  assertions = [
    {
      assertion = config.environment.etc ? "claude-code/managed-settings.json";
      message = "modules/claude-remote-control.nix needs modules/claude-code.nix (the binary and its managed settings).";
    }
  ];

  # A system unit with User= rather than a Home Manager user unit: it starts
  # at boot with no login and no linger, and stays avocado-only (the Home
  # Manager profile is shared with g8way).
  systemd.services.claude-remote-control = {
    description = "Claude Code Remote Control in ${repoDir}";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = [ repoDir ];

    # Sessions run *inside* this unit's cgroup, including one doing
    # `just deploy`. If switch-to-configuration restarted the unit, that
    # session would kill itself mid-activation. So a changed unit waits for a
    # deliberate restart (from outside, e.g. the Mac) or the next reboot.
    restartIfChanged = false;

    # What a login shell has: the setuid wrappers (sudo), the user's Home
    # Manager profile and the system profile. Each session's Bash tool also
    # sources ~/.zshrc on top of this.
    path = [
      "/run/wrappers"
      "/etc/profiles/per-user/${user}"
      "/run/current-system/sw"
    ];

    serviceConfig = {
      User = user;
      WorkingDirectory = repoDir;
      # `direnv exec` puts the repo's dev shell (just, sops, kubectl,
      # helmfile, ...) in every session's environment, exactly as in a
      # terminal cd'd into the checkout. nix-direnv falls back to the last
      # good environment when the flake stops evaluating, so a broken commit
      # doesn't take down the agent you'd fix it with (`nix develop -c` would).
      # The claude path goes through the system profile, not a store path, so
      # the restart after `just claude-code-update` + deploy picks up the new
      # binary.
      ExecStart = "${lib.getExe pkgs.direnv} exec ${repoDir} /run/current-system/sw/bin/claude remote-control";
      # Also covers a lapsed login: it retries every 30 s (visible in the
      # journal) until someone runs `/login` again.
      Restart = "always";
      RestartSec = "30s";
    };
  };
}
