{
  imports = [
    ./base.nix
    ./amd-site.nix
  ];
  networking.hostName = "amd-7945hx";
  boot.kernelModules = [
    "kvm-amd"
    "amdgpu"
  ];
}
