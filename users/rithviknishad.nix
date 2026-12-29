#
# User: rithviknishad
#
{ pkgs, ... }:
{
  users.mutableUsers = false;

  # zsh is configured per-user via Home Manager; enable it at the system
  # level so it can be a valid login shell.
  programs.zsh.enable = true;

  users.users.rithviknishad = {
    isNormalUser = true;
    description = "Rithvik Nishad";
    extraGroups = [
      "wheel"
      "networkmanager"
      "dialout"
    ];
    shell = pkgs.zsh;
    # The password hash (console/GUI login + sudo) is wired in modules/sops.nix,
    # next to the secret it comes from — so a host can import this user before
    # it has a sops key (a fresh nixos-anywhere install). Until then the
    # account is SSH-key only and root's key (below) does the admin work.
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPaqSwO7pnIjLIbiR2ApU8s73EI8Sya/Kd0orKci8dSh"
      # tellmeY18 (github.com/tellmeY18.keys)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOoUJulOP9ZLy8Ny2LgS6HT7WSg93a4eHwbA412LbOR5"
      # gigincg (github.com/gigincg.keys, fetched 2026-12-28); this user only, not root
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCmnQO6tmKuVpkNYaSuH0rWdwga/dAgrqdXocRybXcPIeaFV7CBjY21GgZoQyrw65zYcHYOKRwUNYe3Oyb7JI4mWxbDBcpRwLCZ04J7HaQtw5oKNzdAPTcTafTb+M+UVESpyd2vABoi+KG1wpVf3gDF8q07yQecPx1CP/4I4p4t3ZHRoWZ0reSmPdBByF+1jJvyFgj0umbvLM85I8vdppM+w8Om7rxNBToExbVI8g2M102AH0oCRXT/J9M7pdQVnWxu/VTed6uOaz0Yk612oynElbKp/7ro4Gw9HbEYdgjXX1lNJulY12pNJl2R9GhroFb8M87qNaVdETv4j0+RyvecQdnnqXUUBzAc3JIBxRQJYoRtRh/lNzdyzHhu13+0803cLv179nxoPzWqwp3XpiX3VAJ6q264p7/9eBYBC9xoSxRdNtgQTGIU09f/SG+muBSrBbHmaZLRnGJ18A5LwWJwmRE7Qv/F+8UHrN6mCBU36M3Er2Yv7Q2OLD+XR72+8s8="
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQC3Ks7tDN8YzhV1l/VKI09JLSHJ/tPEoFT6xktb3gOK0FCW/zhDoSNfngFvIIGjqeSpTmjDh75hSPSR7VyDskoEbXUzCIPM+3ZP+1SnaG5gpfHiMomWK5elasWbkntSWpS513K0D+1C2xe0UM5id31pSKa7I2RpRnS+aUCskF4aYe9VH7YsLA+MZp4iroAfJ2OQ0yKOEtixqudcEWNy7r1VLGUfyE4rWJHz9yIkDJd3GRU9I62iZE33MDNvDZDCOtTOd+QJfzJ2mZeJX9eKZg6/nCwprgFhGLc45d7exRY81XC9iNK/NmRUskVCRvMXdO2n6FUF5fXkv7pjt9H0qODVit07EGspfej02p/fBXGpIRdgVR2RqBpCZiIJMojJ584pZ6He7WTlgxcAmMboSUr9DNCoe13+5xDCelNXxp9/QWj8XLQEyYNgBz6mgR5olYB+1M0jXH1Nu6LEsmSF/PxTkLDMcXVqW5n0gjt1HOq9Lju4ZMTLOIhLJdwD6vpBk3T4PA6PcCMNjP1JEN9Z+Bev9OCM3KStyQHGLcYnQm5L1hboVI9pREM44cP6+xZqE7X6OrPIfVuGMhdXqWw+J2YOI7HwC3WugMLbjkVef3hjxKrNZj08Fzjgl+X8lwTUwzSnZBcKyjDWVP51kDIZYODCcBN63xBg2Cw/Lc3TS6uRiw=="
      # abhimanyurajeesh (github.com/abhimanyurajeesh.keys, fetched 2026-12-29); this user only, not root
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILi1sQhRbffQMwgpksC6n/Ca36Q6QrcHpbHGLK06tJe6"
    ];
  };

  # Root can also be reached with the same key (used by nixos-anywhere).
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPaqSwO7pnIjLIbiR2ApU8s73EI8Sya/Kd0orKci8dSh"
    # tellmeY18 (github.com/tellmeY18.keys)
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOoUJulOP9ZLy8Ny2LgS6HT7WSg93a4eHwbA412LbOR5"
  ];
}
