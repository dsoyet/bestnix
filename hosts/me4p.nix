{ config, pkgs, ... }:
{
  imports = [
    ./base.nix
    ./me4p-site.nix
    ./uki.nix
  ];
  networking.hostName = "me4p";
  systemd.network.networks."10-management" = {
    matchConfig.Name = "enp2s0";
    networkConfig.DHCP = "ipv4";
    dhcpV4Config.ClientIdentifier = "mac";
  };
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./operator.pub ];

  fileSystems."/" = {
    device = "/dev/disk/by-partuuid/2cb58669-db1b-4c31-8c1d-173848f1c59b";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-partuuid/443330e9-6e01-4ad3-9b8e-8d8975315349";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };

  boot = {
    kernelPackages = pkgs.linuxPackages_6_18;
    initrd.availableKernelModules = [
      "xhci_pci"
      "thunderbolt"
      "nvme"
      "ahci"
      "usb_storage"
      "sd_mod"
    ];
    kernelModules = [ "kvm-intel" ];
  };
  # The shared ESP already has another OS's loader/random-seed. Both the
  # EFI stub and bootctl would refresh it independently on a direct UKI boot.
  systemd.services.systemd-boot-random-seed.enable = false;
  system.build.ukiStub = pkgs.runCommand "me4p.efi.stub" { } ''
    ${pkgs.python3}/bin/python3 - <<'PY'
    import os
    from pathlib import Path

    stub = Path("${config.systemd.package}/lib/systemd/boot/efi/linuxx64.efi.stub").read_bytes()
    old = r"\loader\random-seed".encode("utf-16le")
    new = r"\EFI\Linux\me4p.rnd".encode("utf-16le")
    if len(old) != len(new) or stub.count(old) != 1:
        raise SystemExit("Unexpected EFI stub seed path layout")
    Path(os.environ["out"]).write_bytes(stub.replace(old, new))
    PY
  '';

  hardware.cpu.intel.updateMicrocode = true;
  services.fstrim.enable = true;
  environment.systemPackages = [ pkgs.efibootmgr ];
  virtualisation.qemuStateDirectory = "qemu";
  virtualisation.intelSriov.installDriver = true;
}
