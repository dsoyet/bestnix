{ lib, pkgs, modulesPath, personalPkgs, ... }:

let
  bridge = pkgs.bridge.override {
    withIB = true;
    withBinance = true;
  };
in
{
  imports = [
    ./common.nix
    (modulesPath + "/profiles/qemu-guest.nix")
  ];
  nixpkgs.overlays = [
    (import ./overlay.nix)
    personalPkgs.overlays.default
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "ata_piix"
    "sd_mod"
  ];

  boot.loader.grub.enable = true;

  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0-0-0-0";
    content = {
      type = "gpt";
      partitions = {
        bios = {
          size = "2M";
          type = "EF02";
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };

  networking.hostName = "ovh";
  networking.useNetworkd = true;
  environment.systemPackages = [ bridge ];

  system.services.bridge = {
    process.argv = [
      (lib.getExe bridge)
      "--config"
      "/run/credentials/bridge.service/config.toml"
      "serve"
    ];

    systemd.service = {
      environment.HOME = "/var/lib/bridge";

      serviceConfig = {
        DynamicUser = true;
        StateDirectory = "bridge";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/bridge";
        LoadCredential = "config.toml:/etc/bridge/config.toml";
        Restart = "on-failure";
      };
    };
  };

  system.services.ib-gateway = {
    process.argv = [
      (lib.getExe pkgs.ib-gateway-launcher)
    ];

    systemd.service.serviceConfig = {
      DynamicUser = true;
      StateDirectory = "ib";
      RuntimeDirectory = "ib";
      StateDirectoryMode = "0700";
      RuntimeDirectoryMode = "0700";
      LoadCredential = "gateway.toml:/etc/ib/gateway.toml";
      KillMode = "mixed";
      Restart = "no";
      LimitCORE = 0;
    };
  };
  networking.firewall.allowedTCPPorts = [ 80 443 ];

  users.users.share = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQC0xixRgRSmWVb1s9D9lSG9CbBvyToa1nWppPeF0Ae5C1FVKR1NSLh52pq9ib2crcfw7cU8DApeau4FDeYNvq+Kv5a/4kDX7/xjmDu3UmAUb3UaGdmKkBr3QLneTz6TR/99pLXtuIsqHXP3Mi/oGdmrltOlPAJrYQN6xKpyskIEx2Cui1Wy4qlC+t1p6Q/ckeWLXa8NQZ3CCb+acpnB8oU1M3kA0IMRl0GExNQCPKHkX2Y8dQuHvPTEb+gNboCIN0BNiVvVNZjo+CI3Le8xXm6mIr6GNYf5aYTAoEXnaQ0W+0Lht3brXLSvmdXi46UdejMj1FzkK5bC9TMg41wLf5H/EXDMkpDvQ1wuB8cOjOsoG3xITwWmojYTnqBacEDxJYarBq+lL4HW3Dww23o47+7BNbEyip7oyIDAbh8qfrZPhnYJqZqgzwQtZHn5ECPfjrK/tqTQA1j3yn9CqacNuyeKrpC0zuKYchPmVtCcdxX4JPwQrzYdRhWnzJKYP97UtWv7LjfOQGsgNQQwdU7R6ynsjrIMG2QaaAkZkcNClSgeIMmnGwyVKooQyJbCTiy17VITVS7j59P93mGFwJU/zWzfmm+JnqJuXacYmB35oRz36dZBpRpetLjKXnbK6RP+ncsnRJykHxmNXTyZ4jyBKgLNGqARnv6ukztHIlJvSAWWRw== dsoyet@outlook.com"
    ];
  };

  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  nix.settings = {
    trusted-users = [ "root" "share" ];
    experimental-features = [ "nix-command" "flakes" ];
  };
}
