{
  config,
  pkgs,
  lib,
  ...
}:
let
  vms = lib.filterAttrs (_: g: g.enable) config.virtualisation.qemuVMs;
  inventory = pkgs.writeText "gpu-inventory.json" (
    builtins.toJSON {
      inherit (config.virtualisation.intelSriov) pf;
      guests = lib.mapAttrs (_: g: { inherit (g) pci vfIndex; }) vms;
    }
  );
in
{
  imports = [
    ./vm.nix
    ./network.nix
    ./pci.nix
    ./intel.nix
  ];
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "vm-doctor";
      runtimeInputs = with pkgs; [
        kmod
        pciutils
        systemd
      ];
      text = ''
        exec ${pkgs.python3}/bin/python3 -I ${./doctor.py} ${inventory}
      '';
    })
  ];
}
