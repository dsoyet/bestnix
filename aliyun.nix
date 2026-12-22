{ lib, pkgs, modulesPath, ... }:

{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  nixpkgs.hostPlatform = "x86_64-linux";

  boot.initrd.availableKernelModules = [
    "nvme"
    "ahci"
    "xhci_pci"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;

  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/virtio-uf641xmcc0ql3w8q5p18";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "512M";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
            extraArgs = [ "-n" "ESP" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            extraArgs = [ "-L" "nixos" ];
            mountpoint = "/";
          };
        };
      };
    };
  };

  fileSystems."/".device = lib.mkForce "/dev/disk/by-label/nixos";
  fileSystems."/boot".device = lib.mkForce "/dev/disk/by-label/ESP";

  networking.hostName = "aliyun";
  networking.useNetworkd = true;
  networking.firewall.enable = false;
  networking.wireguard.interfaces.wg0 = {
    ips = [ "192.168.64.1/24" ];
    listenPort = 51820;
    privateKeyFile = "/var/lib/wireguard/private.key";
  };
  networking.nat = {
    enable = true;
    internalInterfaces = [ "wg0" ];
    externalInterface = "ens5";
  };
  environment.systemPackages = [
    pkgs.uv
    pkgs.python313
    (pkgs.writeShellApplication {
      name = "wg-peer";
      runtimeInputs = with pkgs; [
        wireguard-tools
        systemd
        coreutils
        gnugrep
        gnused
        gawk
        util-linux
        qrencode
      ];
      text = builtins.readFile ./wg-peer.sh;
    })
  ];

  services.caddy = {
    enable = true;
    environmentFile = "/var/lib/api.env";

    virtualHosts."dsoleaf.top".extraConfig = ''
      @api path /api /api/*

      handle @api {
        @authorized expression `size({env.API_KEY}) == 64 && {header.X-Api-Key} == {env.API_KEY}`

        handle @authorized {
          handle /api/mcp/test {
            rewrite * /mcp
            reverse_proxy 127.0.0.1:18999 {
              header_up Host {upstream_hostport}
              header_up -X-API-Key
            }
          }
        }
      }

      handle {
        root * ${pkgs.writeTextDir "index.html" (builtins.readFile ./index.html)}
        file_server
      }
    '';
  };

  environment.etc."uv/uv.toml".text = ''
    python-preference = "only-system"
    python-downloads = "never"

    [[index]]
    url = "https://mirrors.aliyun.com/pypi/simple/"
    default = true
  '';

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
    substituters = [
      "https://mirror.sjtu.edu.cn/nix-channels/store?priority=10"
      "https://mirrors.cernet.edu.cn/nix-channels/store?priority=20"
      "https://cache.nixos.org?priority=40"
    ];

    experimental-features = [ "nix-command" "flakes" ];
    auto-optimise-store = true;
  };
}
