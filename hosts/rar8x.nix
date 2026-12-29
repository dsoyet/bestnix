{ pkgs, ... }:
{
  imports = [
    ./base.nix
    ./amd-site.nix
    ./uki.nix
  ];
  networking.hostName = "rar8x";
  systemd.network.networks."10-management" = {
    matchConfig.Name = "enp7s0";
    networkConfig.DHCP = "ipv4";
    dhcpV4Config.ClientIdentifier = "mac";
  };
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./operator.pub ];

  fileSystems."/" = {
    device = "/dev/disk/by-partuuid/de12aaa0-3ddf-4016-a04e-637b1757d9ac";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-partuuid/7f79629f-ec2c-46ab-a46a-8ffddafc4f56";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };

  boot = {
    initrd.availableKernelModules = [
      "nvme"
      "xhci_pci"
      "usb_storage"
      "usbhid"
      "sd_mod"
    ];
    kernelModules = [ "kvm-amd" ];
    # Prevent Linux from registering the firmware framebuffer before VFIO binds.
    kernelParams = [ "initcall_blacklist=sysfb_init" ];
    blacklistedKernelModules = [
      "amdgpu"
      "nouveau"
    ];
  };
  hardware.cpu.amd.updateMicrocode = true;
  services.fstrim.enable = true;
  environment.systemPackages = [ pkgs.efibootmgr ];
  virtualisation.qemuStateDirectory = "qemu";
}
