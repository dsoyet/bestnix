{ pkgs, ... }:
{
  imports = [
    ./base.nix
    ./intel-site.nix
  ];
  networking.hostName = "intel-13500h";
  boot.kernelPackages = pkgs.linuxPackages_6_18;
  boot.kernelModules = [ "kvm-intel" ];
  virtualisation.intelSriov.installDriver = true;
}
