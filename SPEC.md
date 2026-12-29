# bestnix

Keep the existing aliyun and ovh systems independent of two headless x86_64
NixOS hosts managed over SSH. Local site modules supply storage, access keys,
network links and PCI inventory. Keep offline validation independent of deployment.

- me4p (AZW ME Pro, Windows CS34) uses Linux 6.18 and strongtz 2026.11.26.
  Use ext4 p5 and the existing FAT32 ESP by PARTUUID, enp2s0 IPv4 DHCP
  with MAC client ID, key-only SSH, Intel microcode, TRIM and /var/lib/qemu.
  Follow the rar8x UKI, recovery, BootNext and preservation rules below.
  Provision seven isolated VFs, bind only assigned indices via driver_override.
  No permanent guests, autostart or external bridge during host acceptance.
  Keep the PF on i915, create 1–7 VFs without autoprobe and resolve indices
  through sysfs. Never destroy live VFs. Optional XeLP CCS compatibility.
- rar8x (Lenovo 82WM, Windows CS65) runs without host graphics or framebuffer.
  Use the existing p5 as ext4 and the shared FAT32 ESP by PARTUUID, wired enp7s0 DHCP,
  key-only SSH, AMD microcode, periodic TRIM and /var/lib/qemu for VM data.
  No guest autostart or external bridge. Boot an unsigned generation-specific
  UKI directly via NixOS at EFI/Linux/nixos.efi. Keep the previous image and
  closure on boot updates. Preserve GPT, existing EFI files, Windows, firmware
  security settings and BootOrder. Use BootNext before every managed reboot.
  Bind the RTX 4060 Laptop and audio to win-rtx and Radeon 610M to win-amd
  in the initrd by BDF and vendor/device. Never reset a shared bus.
  Require isolated groups and exclusive ownership. No unsafe
  overrides. ROMs, reset methods and device properties are opt-in.
- virtualisation.qemuVMs declares independent Q35/KVM guests with host CPU,
  topology, memory, VirtIO disk and network, UEFI, optional TPM, USB, PCI,
  installation media and local VNC. Use loopback user forwards or a dedicated
  TAP on an explicit networkd bridge. Reject resource collisions.
- Run foreground QEMU under per-guest accounts supervised by systemd.
  Validate resources before start. Preserve writable disks, VARS and TPM.
  Initialize disks explicitly. Apply changes on manual restart. Prefer local
  QMP powerdown with bounded termination. Provide vm CLI and read-only diagnostics.
- Validate through offline tests, flake evaluation and builds. Document installation,
  Windows 11 and Server 2025 examples, physical GPU and concurrency acceptance.
  Build a single English Windows 11 IoT 26H2 QCOW2 offline on CS64 via DISM,
  GPT VHDX, VirtIO injection and BCDBoot. Keep it read-only under
  /var/lib/qemu/images with separate guest overlays, identities, VARS, TPM
  and loopback remote management including RDP. Keep secrets out of Git.
  Validate binding, guest drivers, hardware rendering, display, reset and
  concurrent operation separately on hardware. Preserve the single-GPU
  recovery generation and UKI throughout dual-GPU testing.
