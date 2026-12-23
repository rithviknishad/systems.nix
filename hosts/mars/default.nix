#
# Host: mars (Dell Latitude 5520 laptop, was a NixOS box named "teleicu-poc")
#
# Named for the fourth planet: it's the cluster's fourth k3s node. A small
# rocky planet rather than a giant (16 GB for now), but solid ground: its
# disk is healthy, so workloads may be pinned here WITH their volumes.
#
# Role: k3s *agent* (worker), no display. Built up in layers like the other
# agents (see docs/src/content/docs/platform/fleet.md).
# Layers so far: minimal base (SSH, ZFS, user, mDNS) + laptop-as-server bits
# (lid, sleep, battery charge cap), installed 2026-12-23. Then sops
# (secrets/mars.yaml, decrypted via the SSH host key) + tailscale + k3s agent
# (modules/k3s-agent.nix: joins avocado over the tailnet, tainted so
# workloads only land here by opting in; unlike headless, pinned workloads
# may keep local-path volumes here) + host ZFS/SMART metrics
# (modules/monitoring.nix) + Claude Code (modules/claude-code.nix).
#
# LAN NIC: enp0s31f6 (Intel I219-V, MAC 00:be:43:02:dd:8f). DHCP with no
# router reservation — if the address moves, find it again by MAC:
#   nmap -sn 192.168.165.0/24 | grep -i -B2 00:be:43:02:dd:8f
#
{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
    ../../modules/base.nix
    ../../modules/ssh.nix
    ../../modules/zfs.nix
    ../../modules/avahi.nix
    ../../modules/sops.nix
    ../../modules/tailscale.nix
    ../../modules/k3s-agent.nix
    # Host ZFS + SMART textfile metrics for node-exporter (docs/src/content/docs/platform/monitoring.md).
    ../../modules/monitoring.nix
    # Claude Code + its managed settings/memory (docs/src/content/docs/platform/claude-code.md).
    ../../modules/claude-code.nix
    ../../users/rithviknishad.nix
  ];

  networking.hostName = "mars";

  networking.networkmanager.enable = true;

  # mDNS on the LAN NIC only (see modules/avahi.nix) — `mars.local`.
  services.avahi.allowInterfaces = [ "enp0s31f6" ];

  # It's a laptop running as a server: logind suspends on lid close by default
  # (even with no desktop), which takes the node off the network and looks
  # exactly like a crash. Ignore the lid in every power state, and remove the
  # sleep targets outright so nothing else can suspend it either.
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # The battery sits on AC around the clock, and it's already down to ~49% of
  # its design capacity (probe, 2026-12-23). Holding a Li-ion cell near full
  # all the time wears it fastest and is what makes laptop batteries swell,
  # so cap charging at 50-60% (Dell's "Custom" mode, via dell_laptop). What's
  # left still rides out a short power cut. Dell keeps the setting in
  # firmware; this re-asserts it every boot so the repo stays the truth.
  # Start is written before end so the pair is never inverted mid-way (the
  # driver validates each write against the other threshold). The wait covers dell_laptop registering its battery attributes after
  # the battery itself appears. If it fails, NodeSystemdServiceFailed says so.
  systemd.services.battery-charge-limit = {
    description = "Cap battery charging at 50-60% (always on AC)";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      bat=/sys/class/power_supply/BAT0
      for _ in $(seq 1 30); do
        [ -w "$bat/charge_control_end_threshold" ] && break
        sleep 1
      done
      echo 50 > "$bat/charge_control_start_threshold"
      echo 60 > "$bat/charge_control_end_threshold"
      echo Custom > "$bat/charge_types"
      echo "battery: $(cat "$bat/charge_types"), $(cat "$bat/charge_control_start_threshold")-$(cat "$bat/charge_control_end_threshold")%"
    '';
  };

  # The NixOS release this config was authored against. Do not change
  # casually after install — it governs stateful defaults.
  system.stateVersion = "26.11";
}
