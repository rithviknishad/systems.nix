#
# disko: single ZFS pool on ONE disk (NO redundancy).
#
#   nvme0n1 = Samsung PM9A1 256GB (behind Intel VMD) -> ESP (/boot) + zfs
#
# !!! NO FAULT TOLERANCE !!!
# If the disk fails, the ENTIRE pool (including the OS) is lost.
# The disk is ERASED by disko/nixos-anywhere. It previously held another
# NixOS install's pool (hostname `teleicu-poc`), wiped by this install.
#
# SMART at probe time (2026-12-23): PASSED. 38% of rated endurance used
# (44 TB written), available spare 100%, 0 media/integrity errors, 0 error
# log entries, 9,996 power-on hours, 84 unsafe shutdowns, 32°C. Healthy, so
# unlike headless this node may hold state for workloads pinned to it.
#
{
  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-PM9A1_NVMe_Samsung_256GB__S65TNF1R955686";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "rpool";
              };
            };
          };
        };
      };
    };

    zpool = {
      rpool = {
        type = "zpool";
        # No `mode` => a single top-level vdev made of one disk (no
        # redundancy; capacity = that one partition).
        mode = "";
        options = {
          ashift = "12";
          autotrim = "on";
        };
        rootFsOptions = {
          mountpoint = "none";
          compression = "zstd";
          acltype = "posixacl";
          xattr = "sa";
          relatime = "on";
          # Opt-in by default: datasets that need rolling snapshots override
          # this to "true" below. modules/zfs.nix owns which those are and
          # reconciles them on a live pool (disko only runs at install time).
          "com.sun:auto-snapshot" = "false";
        };

        datasets = {
          "root" = {
            type = "zfs_fs";
            mountpoint = "/";
            options.mountpoint = "legacy";
          };
          "nix" = {
            type = "zfs_fs";
            mountpoint = "/nix";
            options = {
              mountpoint = "legacy";
              atime = "off";
            };
          };
          # /var holds /var/lib/rancher/k3s: the k3s agent state (containerd
          # images) and the local-path PVCs of any workload deliberately
          # pinned to mars. Snapshotted, but snapshots die with this disk:
          # they're undo, not backup.
          "var" = {
            type = "zfs_fs";
            mountpoint = "/var";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
          "home" = {
            type = "zfs_fs";
            mountpoint = "/home";
            options = {
              mountpoint = "legacy";
              "com.sun:auto-snapshot" = "true";
            };
          };
        };
      };
    };
  };
}
