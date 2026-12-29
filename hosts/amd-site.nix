{
  # Reserve the complete group in the initrd. No disk is created at boot.
  virtualisation.qemuVMs.gpu = {
    enable = true;
    autoStart = false;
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
}
