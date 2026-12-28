{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  digest = name: builtins.hashString "sha256" "${config.networking.hostName}/${name}";
  tap = name: "tap" + builtins.substring 0 12 (digest name);
  guest = types.submodule (
    { name, config, ... }:
    let
      net = config.network;
      forward = f: ",hostfwd=${f.protocol}:127.0.0.1:${toString f.hostPort}-:${toString f.guestPort}";
    in
    {
      options = {
        network = {
          mac = mkOption {
            type = types.strMatching "[0-9a-f][02468ace](:[0-9a-f]{2}){5}";
            default =
              "02:"
              + lib.concatMapStringsSep ":" (i: builtins.substring i 2 (digest name)) [
                0
                2
                4
                6
                8
              ];
          };
          bridge = mkOption {
            type = types.nullOr (types.strMatching "[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}");
            default = null;
            description = "Existing bridge for a networkd TAP. Null selects user networking.";
          };
          forwards = mkOption {
            type = types.listOf (
              types.submodule {
                options = {
                  hostPort = mkOption { type = types.ints.between 1024 65535; };
                  guestPort = mkOption { type = types.ints.between 1 65535; };
                  protocol = mkOption {
                    type = types.enum [
                      "tcp"
                      "udp"
                    ];
                    default = "tcp";
                  };
                };
              }
            );
            default = [ ];
          };
        };
        networkArgs = mkOption {
          type = types.listOf types.str;
          readOnly = true;
          default = [
            "-netdev"
            (
              if net.bridge == null then
                "user,id=net0" + lib.concatMapStrings forward net.forwards
              else
                "tap,id=net0,ifname=${tap name},script=no,downscript=no"
            )
            "-device"
            "virtio-net-pci,netdev=net0,mac=${net.mac}"
          ];
        };
      };
    }
  );
  guests = lib.filterAttrs (_: g: g.enable) config.virtualisation.qemuVMs;
  bridged = lib.filterAttrs (_: g: g.network.bridge != null) guests;
  ports = lib.concatMap (
    g:
    map (f: "${f.protocol}:${toString f.hostPort}") g.network.forwards
    ++ lib.optional (g.vncDisplay != null) "tcp:${toString (5900 + g.vncDisplay)}"
  ) (lib.attrValues guests);
in
{
  options.virtualisation.qemuVMs = mkOption { type = types.attrsOf guest; };
  config = {
    assertions = [
      {
        assertion = lib.allUnique ports;
        message = "Duplicate VM host port (including VNC).";
      }
      {
        assertion = lib.allUnique (map (g: g.network.mac) (lib.attrValues guests));
        message = "Duplicate VM MAC.";
      }
      {
        assertion = lib.all (g: g.network.forwards == [ ]) (lib.attrValues bridged);
        message = "Port forwards require user networking.";
      }
    ];
    systemd = {
      network.netdevs = lib.mapAttrs' (
        name: _:
        lib.nameValuePair "30-${tap name}" {
          netdevConfig = {
            Kind = "tap";
            Name = tap name;
          };
          tapConfig.User = "qemu-${name}";
        }
      ) bridged;
      network.networks = lib.mapAttrs' (
        name: g:
        lib.nameValuePair "30-${tap name}" {
          matchConfig.Name = tap name;
          networkConfig = {
            Bridge = g.network.bridge;
            ConfigureWithoutCarrier = true;
          };
          linkConfig.RequiredForOnline = false;
        }
      ) bridged;
      services = lib.mapAttrs' (
        name: g:
        lib.nameValuePair "qemu-vm-${name}" {
          after = [ "systemd-networkd.service" ];
          serviceConfig.ExecStartPre = [
            (pkgs.writeShellScript "wait-${tap name}" ''
              for i in {1..30}; do
                if test -d /sys/class/net/${g.network.bridge}/bridge && test /sys/class/net/${tap name}/master -ef /sys/class/net/${g.network.bridge}; then exit 0; fi
                ${pkgs.coreutils}/bin/sleep 1
              done
              echo "${tap name} not attached to ${g.network.bridge}" >&2
              exit 1
            '')
          ];
        }
      ) bridged;
    };
  };
}
