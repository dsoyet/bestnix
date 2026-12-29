let
  windows = {
    enable = true;
    autoStart = false;
    vcpus = 8;
    memoryMiB = 16384;
    tpm = true;
    disk.base = "/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2";
  };
  forwards = rdp: ssh: [
    {
      hostPort = rdp;
      guestPort = 3389;
    }
    {
      hostPort = ssh;
      guestPort = 22;
    }
  ];
in
{
  virtualisation.qemuVMs = {
    win-rtx = windows // {
      vncDisplay = 1;
      network.forwards = forwards 13389 10022;
      pci = [
        {
          bdf = "0000:01:00.0";
          id = "10de:28e0";
          early = true;
        }
        {
          bdf = "0000:01:00.1";
          id = "10de:22be";
          early = true;
        }
      ];
    };
    win-amd = windows // {
      video = false;
      network.forwards = forwards 23389 20022;
      pci = [
        {
          bdf = "0000:08:00.0";
          id = "1002:164e";
          # The Windows driver fails with Code 43 on the Q35 root bus.
          pcieRootPort = true;
          properties.x-vga = "on";
          rom = "/var/lib/qemu/images/rar8x-610m-gop.rom";
          early = true;
        }
      ];
    };
  };
}
