# bestnix

Keep the existing aliyun and ovh systems independent of two headless x86_64
NixOS hosts managed over SSH. Local site modules supply storage, access keys,
network links and PCI inventory. Keep offline validation independent of deployment.

- me4p (AZW ME Pro, Windows CS34) uses Linux 6.18 and strongtz 2026.11.26.
  Use ext4 p5 and the existing FAT32 ESP by PARTUUID, enp2s0 IPv4 DHCP
  with MAC client ID, key-only SSH, Intel microcode, TRIM and /var/lib/qemu.
  Follow the rar8x UKI, recovery, persistent NixOS-first BootOrder and
  preservation rules below.
  Provision seven isolated VFs, bind only assigned indices via driver_override.
  Preserve generation 2 UKI and closure separately. Declare win-vf0..6
  (ME4P-VF0..6), one VF per index, four vCPUs, 8192 MiB each (6144 if
  measured headroom requires), separate overlays, TPM, VARS and identities.
  Loopback SSH 31022+i and RDP 31389+i. No autostart or external bridge.
  Validate signed Intel drivers and actual D3D11/12, Vulkan buffer transfer
  and raster, wgpu readbacks on the same hardware. Check RDP rendering and
  encoding separately. Functional acceptance requires seven online guests,
  SSH access, working Intel drivers and verified hardware readbacks.
  Reserve full stability tests for explicit opt-in. Stage 1/2/4/7 guests,
  measure 500+ reads and 30 minutes concurrent load, three internal reboots
  and three stop/start cycles per VF under peer load, two fleet restarts,
  then host reboot. Stop on GPU/IOMMU faults. Record structured evidence.
  Keep the PF on i915, create 1–7 VFs without autoprobe and resolve indices
  through sysfs. Never destroy live VFs. Optional XeLP CCS compatibility.
- rar8x (Lenovo 82WM, Windows CS65) runs without host graphics or framebuffer.
  Use the existing p5 as ext4 and the shared FAT32 ESP by PARTUUID, wired enp7s0 DHCP,
  key-only SSH, AMD microcode, periodic TRIM and /var/lib/qemu for VM data.
  No guest autostart or external bridge. Boot an unsigned generation-specific
  UKI directly via NixOS at EFI/Linux/nixos.efi. Keep the previous image and
  closure on boot updates. Preserve GPT, existing EFI files, Windows, firmware
  security settings and the relative order of other boot entries. At initial
  registration or repair, reuse or create one active NixOS entry and put it
  first in persistent BootOrder with operator approval. Reserve BootNext for
  one-shot overrides. UKI updates leave firmware entries and order alone.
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

## Standalone UKI experiment (M1, VM only)

Build an independent x86_64 NixOS EFI application with the complete Netboot
ramdisk, volatile root and writable in-memory store. Boot directly from a
FAT32 ESP in OVMF. Provide DHCP, key-only SSH administration as share, Bash,
disk tools and kernel NTFS3. A volume labelled SHARE may back /home/share.
Missing, blank or unmountable media must not prevent remote administration.
Keep private keys outside source and image. Verify independent reboots and
NTFS persistence, measure sizes, startup and memory. No host activation,
physical disk changes or firmware updates. Defer the M1 application suite.
