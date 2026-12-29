# bestnix

Keep the existing aliyun and ovh systems independent of two headless x86_64
NixOS hosts managed over SSH. Local site modules supply storage, access keys,
network links and PCI inventory. No deployment or disk changes during validation.

- intel-13500h uses Linux 6.18 and the strongtz 2026.11.26 i915 module.
  Keep the PF on i915, create 1–7 VFs without autoprobe and resolve indices
  through sysfs. Never destroy live VFs. Optional XeLP CCS compatibility.
- rar8x (Lenovo 82WM, Windows CS65) retains Radeon graphics. Use the existing
  p5 as ext4 and the shared FAT32 ESP by PARTUUID, wired enp7s0 DHCP,
  key-only SSH, AMD microcode, periodic TRIM and /var/lib/qemu for VM data.
  No guest autostart or external bridge. Boot an unsigned generation-specific
  UKI directly via NixOS at EFI/Linux/nixos.efi. Keep the previous image and
  closure on boot updates. Preserve GPT, existing EFI files, Windows, firmware
  security settings and BootOrder. Use BootNext for the first boot.
  Assign explicitly identified PCI functions
  (initially RTX 4060 Laptop and audio) by BDF and vendor/device, optionally
  early in boot. Require isolated groups and exclusive ownership. No unsafe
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
  Hardware results require separate physical testing.
