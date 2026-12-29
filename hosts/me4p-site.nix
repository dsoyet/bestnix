{ lib, ... }:
let
  windows = vfIndex: {
    name = "win-vf${toString vfIndex}";
    value = {
      inherit vfIndex;
      vfPcieRootPort = true;
      video = false;
      vfXvga = true;
      vfRom = "/var/lib/qemu/images/me4p-gop.efi";
      enable = true;
      autoStart = false;
      vcpus = 4;
      memoryMiB = 8192;
      tpm = true;
      disk.base = "/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2";
      network.forwards = [
        {
          hostPort = 31022 + vfIndex;
          guestPort = 22;
        }
        {
          hostPort = 31389 + vfIndex;
          guestPort = 3389;
        }
      ];
    };
  };
in
{
  virtualisation.intelSriov = {
    enable = true;
    pf = "0000:00:02.0";
    count = 7;
    enableCcs = true;
  };
  virtualisation.qemuVMs = builtins.listToAttrs (lib.genList windows 7);
}
