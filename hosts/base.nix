{
  pkgs,
  lib,
  modulesPath,
  ...
}:
{
  imports = [
    "${modulesPath}/profiles/minimal.nix"
    ../modules
  ];
  nixpkgs.hostPlatform = "x86_64-linux";
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  system.stateVersion = "26.11";

  # Deliberately unbootable until replaced by site inventory.
  fileSystems."/" = {
    device = lib.mkDefault "UNCONFIGURED";
    fsType = lib.mkDefault "auto";
  };
  boot.loader.systemd-boot.enable = true;
  boot.kernelModules = [ "vfio_pci" ];
  hardware.enableRedistributableFirmware = true;
  networking.useDHCP = false;
  networking.useNetworkd = true;
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  environment.systemPackages = with pkgs; [
    gitMinimal
    pciutils
    usbutils
    ethtool
    OVMFFull.fd
  ];
}
