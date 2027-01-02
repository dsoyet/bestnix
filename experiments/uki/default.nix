{ publicKey }:
let
  lock = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes.nixpkgs.locked;
  nixpkgs = builtins.fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/${lock.rev}.tar.gz";
    sha256 = lock.narHash;
  };
  system = import (nixpkgs + "/nixos") {
    system = "x86_64-linux";
    configuration = { config, modulesPath, pkgs, ... }: {
      imports = [
        (modulesPath + "/installer/netboot/netboot.nix")
        (modulesPath + "/profiles/minimal.nix")
      ];
      system.stateVersion = "26.11";
      networking.hostName = "ramuki";
      networking.useNetworkd = true;
      networking.useDHCP = true;
      boot.kernelPackages = pkgs.linuxPackages_6_18;
      boot.kernelModules = [ "ntfs3" "virtio_net" "virtio_blk" ];
      boot.kernelParams = [ "console=ttyS0,115200" ];
      boot.uki.settings.UKI.Initrd = "${config.system.build.netbootRamdisk}/initrd";
      netboot.squashfsCompression = "zstd -Xcompression-level 8";
      users.users.share = {
        uid = 1000;
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        openssh.authorizedKeys.keys = [ publicKey ];
      };
      security.sudo.wheelNeedsPassword = false;
      services.openssh = {
        enable = true;
        authorizedKeysInHomedir = false;
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
          AllowUsers = [ "share" ];
        };
      };
      environment.systemPackages = [ pkgs.util-linux pkgs.iproute2 ];
      fileSystems."/home/share" = {
        device = "/dev/disk/by-label/SHARE";
        fsType = "ntfs3";
        noCheck = true;
        options = [
          "nofail" "x-systemd.device-timeout=3s" "x-systemd.mount-timeout=5s"
          "uid=1000" "gid=100" "umask=0077" "nodev" "nosuid"
        ];
      };
      # The ESP is never mounted or written by this live system.
      systemd.services.systemd-boot-random-seed.enable = false;
      systemd.services.sshd.after = [ "home-share.mount" ];
    };
  };
  inherit (system) pkgs;
  inherit (system.config.system) build;
in {
  inherit (build) uki toplevel squashfsStore;
  tools = pkgs.buildEnv {
    name = "uki-test-tools";
    paths = with pkgs; [ qemu_kvm OVMF.fd dosfstools mtools ntfs3g gptfdisk ];
  };
}
