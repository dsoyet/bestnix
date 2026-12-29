{ pf }:
{
  virtualisation.intelSriov = {
    enable = true;
    inherit pf;
    count = 3;
  };

  virtualisation.qemuVMs = {
    win11 = {
      enable = true;
      memoryMiB = 8192;
      vcpus = 4;
      disk.sizeGiB = 100;
      tpm = true;
      installISO = "/var/lib/qemu/iso/windows11.iso";
      virtioISO = "/var/lib/qemu/iso/virtio-win.iso";
      vncDisplay = 1;
      vfIndex = 0;
      network.forwards = [
        {
          hostPort = 13389;
          guestPort = 3389;
        }
      ];
    };

    # Select Desktop Experience in Windows Server Setup.
    server = {
      enable = true;
      memoryMiB = 8192;
      vcpus = 4;
      installISO = "/var/lib/qemu/iso/server2025.iso";
      virtioISO = "/var/lib/qemu/iso/virtio-win.iso";
      vncDisplay = 2;
      vfIndex = 1;
      network.forwards = [
        {
          hostPort = 23389;
          guestPort = 3389;
        }
      ];
    };

    # Experimental Server Core on an isolated bridge.
    core = {
      enable = true;
      installISO = "/var/lib/qemu/iso/server2025.iso";
      virtioISO = "/var/lib/qemu/iso/virtio-win.iso";
      vncDisplay = 3;
      vfIndex = 2;
      network.bridge = "brlab";
    };
  };

  systemd.network.netdevs."20-brlab".netdevConfig = {
    Name = "brlab";
    Kind = "bridge";
  };
  systemd.network.networks."20-brlab" = {
    matchConfig.Name = "brlab";
    networkConfig = {
      ConfigureWithoutCarrier = true;
      LinkLocalAddressing = "no";
      IPv6AcceptRA = false;
    };
    linkConfig.RequiredForOnline = "no";
  };
}
