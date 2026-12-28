{ gpu, audio }:
{
  virtualisation.qemuVMs.win11 = {
    enable = true;
    memoryMiB = 8192;
    vcpus = 4;
    disk.sizeGiB = 100;
    tpm = true;
    installISO = "/srv/iso/windows11.iso";
    virtioISO = "/srv/iso/virtio-win.iso";
    vncDisplay = 1;
    network.forwards = [
      {
        hostPort = 13389;
        guestPort = 3389;
      }
    ];
    pci = [
      (gpu // { early = true; })
      (audio // { early = true; })
    ];
  };
}
