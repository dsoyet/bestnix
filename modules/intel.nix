{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkOption types;
  cfg = config.virtualisation.intelSriov;
  guests = lib.filterAttrs (_: vm: vm.enable && vm.vfIndex != null) config.virtualisation.qemuVMs;
  indices = lib.mapAttrsToList (_: vm: vm.vfIndex) guests;
in
{
  options.virtualisation.intelSriov = {
    installDriver = mkOption {
      type = types.bool;
      default = cfg.enable;
      description = "Install the upstream i915 SR-IOV module even before PF inventory.";
    };
    enable = lib.mkEnableOption "Intel GPU VF provisioning";
    pf = mkOption {
      type = types.nullOr (types.strMatching "[0-9a-f]{4}:[0-9a-f]{2}:[01][0-9a-f][.][0-7]");
      default = null;
      description = "Full lowercase PCI BDF of the i915 physical function.";
    };
    count = mkOption {
      type = types.ints.between 1 7;
      default = 1;
      description = "Number of GPU VFs, including any unassigned functions.";
    };
    enableCcs = lib.mkEnableOption "Xe_LP CCS for older guest drivers";
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = !cfg.enable || (cfg.installDriver && cfg.pf != null);
          message = "Intel SR-IOV requires installDriver and an explicit PF.";
        }
        {
          assertion = indices == [ ] || (cfg.enable && lib.all (i: i >= 0 && i < cfg.count) indices);
          message = "vfIndex requires Intel SR-IOV and must be below its count.";
        }
        {
          assertion = lib.allUnique indices;
          message = "Duplicate Intel VF assignment.";
        }
      ];
    }

    (mkIf cfg.installDriver {
      boot = {
        extraModulePackages = [ pkgs.i915-sriov ];
        kernelModules = [ "i915" ];
        blacklistedKernelModules = [ "xe" ];
        kernelParams = [
          "intel_iommu=on"
          "i915.enable_guc=3"
        ]
        ++ lib.optional cfg.enable "i915.max_vfs=${toString cfg.count}"
        ++ lib.optional cfg.enableCcs "i915.xelp_enable_ccs=1";
      };
    })

    (mkIf cfg.enable {
      # Run on each start transaction so a newly assigned VF is bound after
      # a configuration switch. There is deliberately no VF teardown action.
      systemd.services = {
        intel-sriov = {
          description = "Provision i915 virtual functions";
          wantedBy = [ "multi-user.target" ];
          after = [ "systemd-modules-load.service" ];
          restartIfChanged = false;
          serviceConfig = {
            Type = "oneshot";
            TimeoutStartSec = 60;
            ExecStart = lib.concatMapStringsSep " " toString (
              [
                "${pkgs.python3}/bin/python3"
                "-I"
                "${./intel.py}"
                cfg.pf
                cfg.count
              ]
              ++ indices
            );
          };
        };
      }
      // lib.mapAttrs' (
        name: _:
        lib.nameValuePair "qemu-vm-${name}" {
          requires = [ "intel-sriov.service" ];
          after = [ "intel-sriov.service" ];
        }
      ) guests;
    })
  ];
}
