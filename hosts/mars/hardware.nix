#
# Hardware / boot configuration for mars.
# Dell Latitude 5520 laptop (i3-1125G4 Tiger Lake, 4C/8T), 16 GB DDR4-3200
# (2 x 8 GB SODIMM, both slots used; the platform takes up to 2 x 32 GB),
# Dell UEFI (BIOS 1.37) with Secure Boot off, one Samsung PM9A1 256 GB NVMe,
# Intel I219-V GbE (e1000e) as the primary NIC. The AX210 Wi-Fi is present but
# unused.
#
# The NVMe sits behind Intel VMD (BIOS storage mode "RAID On"; the PCI device
# shows up in domain 10000), so `vmd` must be in the initrd or stage 1 never
# sees the root pool. Switching the BIOS to AHCI/NVMe mode would make it
# unnecessary, but it's harmless to keep either way.
#
# Filesystems are defined by disko (./disko.nix) — do NOT add fileSystems here.
#
{ lib, ... }:
{
  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "thunderbolt"
    "vmd"
    "nvme"
    "usb_storage"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  # Bootloader: systemd-boot on UEFI (ESP mounted at /boot by disko).
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = true;

  # --- ZFS ---
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;
  # Unique 8-hex host id, required for ZFS pool ownership.
  networking.hostId = "75b6c328";

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

  hardware.cpu.intel.updateMicrocode = true;
  # i915 (GuC/HuC) and the AX210 load blobs from linux-firmware.
  hardware.enableRedistributableFirmware = true;
}
