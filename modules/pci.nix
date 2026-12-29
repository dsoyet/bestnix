{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  rom = mkOption {
    type = types.nullOr (types.strMatching "/[^,[:cntrl:]]+");
    default = null;
    description = "Absolute path to an optional ROM readable by this VM.";
  };
  device = types.submodule {
    options = {
      bdf = mkOption { type = types.strMatching "[0-9a-f]{4}:[0-9a-f]{2}:[01][0-9a-f][.][0-7]"; };
      id = mkOption { type = types.strMatching "[0-9a-f]{4}:[0-9a-f]{4}"; };
      early = lib.mkEnableOption "binding in the systemd initrd before udev coldplug";
      pcieRootPort = lib.mkEnableOption "a dedicated guest PCIe root port for this function";
      inherit rom;
      resetMethod = mkOption {
        type = types.nullOr (types.strMatching "[a-z0-9_]+");
        default = null;
      };
      properties = mkOption {
        type = types.attrsOf (types.strMatching "[^,]+");
        default = { };
        description = "Additional QEMU vfio-pci device properties.";
      };
    };
  };
  sriov = config.virtualisation.intelSriov;
  vms = lib.filterAttrs (_: vm: vm.enable) config.virtualisation.qemuVMs;
  devices = lib.concatMap (vm: vm.pci) (lib.attrValues vms);
  addresses = map (d: d.bdf) devices;
  early = lib.filterAttrs (_: ds: ds != [ ]) (
    lib.mapAttrs (_: vm: builtins.filter (d: d.early) vm.pci) vms
  );
  helper = "${pkgs.python3}/bin/python3 -I ${./pci.py}";
in
{
  options.virtualisation.qemuVMs = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          pci = mkOption {
            type = types.listOf device;
            default = [ ];
          };
          vfIndex = mkOption {
            type = types.nullOr (types.ints.between 0 6);
            default = null;
          };
          vfRom = rom;
          vfPcieRootPort = lib.mkEnableOption "a dedicated guest PCIe root port for the VF";
          vfXvga = lib.mkEnableOption "VGA forwarding on the VF";
        };
      }
    );
  };

  config = {
    assertions = [
      {
        assertion = lib.allUnique addresses;
        message = "Duplicate PCI assignment in virtualisation.qemuVMs.";
      }
      {
        assertion = !sriov.enable || !(builtins.elem sriov.pf addresses);
        message = "The Intel PF must remain bound to i915.";
      }
      {
        assertion = lib.all (
          vm: vm.vfIndex != null || (vm.vfRom == null && !vm.vfPcieRootPort && !vm.vfXvga)
        ) (lib.attrValues vms);
        message = "VF options require vfIndex.";
      }
      {
        assertion = lib.all (
          d:
          !(d.pcieRootPort && (d.properties ? bus || d.properties ? addr))
          && lib.all (
            k:
            builtins.match "[a-zA-Z0-9._-]+" k != null
            && !(builtins.elem k [
              "host"
              "sysfsdev"
              "romfile"
              "driver"
              "fd"
              "iommufd"
            ])
          ) (builtins.attrNames d.properties)
        ) devices;
        message = "Invalid or reserved vfio-pci property.";
      }
    ];

    boot.initrd = lib.mkIf (early != { }) {
      kernelModules = [ "vfio_pci" ];
      systemd.services = lib.mapAttrs' (
        name: ds:
        lib.nameValuePair "vfio-early-${name}" {
          wantedBy = [ "sysinit.target" ];
          wants = [ "systemd-modules-load.service" ];
          before = [ "systemd-udev-trigger.service" ];
          after = [ "systemd-modules-load.service" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig.Type = "oneshot";
          # Validate the whole assignment before writing any overrides. Never
          # unbind an active driver, even if the PCI ID and location match.
          script = ''
            set -eu
            cd /sys/bus/pci/devices
            fail() { echo "$bdf: $*" >&2; exit 1; }
            assigned=" ${lib.concatMapStringsSep " " (d: d.bdf) ds} "
            check() {
              bdf=$1
              test -d "$bdf" || fail "missing PCI function"
              read -r vendor < "$bdf/vendor"
              read -r device < "$bdf/device"
              test "''${vendor#0x}:''${device#0x}" = "$2" || fail "unexpected PCI ID"
              test ! -L "$bdf/physfn" || fail "VF requires vfIndex"
              test ! -L "$bdf/driver" || test "$bdf/driver" -ef ../drivers/vfio-pci || fail "driver busy"
              test -e "$bdf/iommu_group/devices/$bdf" || fail "no IOMMU group"
              for peer in "$bdf"/iommu_group/devices/*; do
                case "$assigned" in
                  *" ''${peer##*/} "*) ;;
                  *) fail "unassigned or late-bound group member: $peer" ;;
                esac
              done
            }
            ${lib.concatMapStringsSep "\n" (d: "check ${d.bdf} ${d.id}") ds}
            for bdf in $assigned; do
              echo vfio-pci > "$bdf/driver_override"
              if ! test -L "$bdf/driver"; then
                echo "$bdf" > ../drivers/vfio-pci/bind
              fi
              test "$bdf/driver" -ef ../drivers/vfio-pci || fail "VFIO bind failed"
            done
          '';
        }
      ) early;
    };

    systemd.services = lib.mapAttrs' (
      name: vm:
      let
        spec = pkgs.writeText "pci-${name}.json" (
          builtins.toJSON {
            inherit (vm)
              pci
              vfIndex
              vfRom
              vfPcieRootPort
              vfXvga
              ;
            inherit (sriov) pf;
          }
        );
      in
      lib.nameValuePair "qemu-vm-${name}" {
        serviceConfig = {
          # Keep cleanup even if PCI is removed while the guest is running.
          ExecStopPost = [ "+${helper} release ${name}" ];
        }
        // lib.optionalAttrs (vm.pci != [ ] || vm.vfIndex != null) {
          ExecStartPre = [ "+${helper} prepare ${name} ${spec}" ];
          LimitMEMLOCK = "infinity";
        };
      }
    ) vms;
  };
}
