# GPU passthrough on me4p and rar8x

## me4p: Intel Iris Xe VF

The Windows hardware ID is `PCI\VEN_8086&DEV_A7A0&SUBSYS_22128086&REV_04`.
The locally archived ASUS 32.0.101.6127 package only matched other subsystems.
[Intel 32.0.101.7092](https://www.intel.com/content/www/us/en/download/864990/929468/intel-11th-14th-gen-processor-graphics.html)
has a generic DEV_A7A0 entry in iigd_dch.inf. Verified the Intel installer signature,
published SHA-512, and Microsoft Windows Hardware Compatibility Publisher signature on igdlh.cat.

| File | SHA-256 |
| --- | --- |
| gfx_win_101.7092.exe | `9643cc60a899ceadf65df2ec80c17cdb69daeb41cdb2c9ccde0d214a79f968f8` |
| Graphics/iigd_dch.inf | `1d7b0a25b71f924025875f24b8832ade7c39234965a782dcd34b3a53bca69847` |
| Graphics/igdlh.cat | `d5647c1ac7da82de86bb7e57fb60ca446353ff6b7b1a1750b580e0630ffa2142` |
| M4UA001 Intel GOP | `879aa6a1cf0fb86fd67ce89383bc294cc034026dd21879962d38b4a6e4116db3` |

Use only the matching local GOP. On this ME Pro, mtd0 was the BIOS region.
Read via the read-only /dev/mtd0ro character device. With UEFIExtract 0.40.0
dump leaf bodies, locate the UTF-16LE string `Intel(R) GOP Driver` and check
the PE32+ x64 EFI boot service driver (157184 bytes, file GUID
A0327FE0-1FDA-4E5B-905D-B510C45A61D0). Verify the digest and install the
body as root:root mode 0444 at `/var/lib/qemu/images/me4p-gop.efi`.
Keep firmware and driver packages outside Git and the Nix Store.

VF0 on Windows 26300.9457, QEMU 11.1.2, Linux 6.18.70, i915 2026.11.26-sriov:

| Trial | Intel VF result |
| --- | --- |
| Q35 root bus, emulated VGA, Microsoft basic driver | Code 10, DXGI hardware probe rejected |
| Same with Intel 7092, including Windows restart | Code 43 |
| Separate root port with VGA | Code 43 |
| Separate port without VGA | Code 43 |
| Add local GOP | Code 43 |
| Add x-vga | Code 43 |
| Same pure VF topology after enabling CCS on host | Code 0, hardware readbacks passed |

The host initially exposed no ccs0. The [pinned Windows instructions](https://github.com/strongtz/i915-sriov-dkms/blob/2026.11.26/docs/install-windows-guest.md)
and [Xe_LP CCS discussion](https://github.com/strongtz/i915-sriov-dkms/issues/498)
informed the comparison. The CCS trial included a host reboot and completed
OOBE. The table establishes a working combination on VF0. It does not establish
that every option is individually necessary. Keep enableCcs site-specific.
The VF has a stable guest attachment at rp1/00.0. Resolve the host VF from
virtfnN each time, regardless of enumeration order. The PF and all VFs share
the same PCI ID. See [me4p](me4p.md) for the other guests and reset evidence.

## rar8x

Keep wired SSH and the [single-GPU recovery UKI](rar8x.md) and closure available. Confirm
NixOS is first in BootOrder and check for BootNext overrides before rebooting. The [site configuration](../hosts/amd-site.nix)
leaves both guests stopped. VNC shows the emulated display and has no password.
Use SSH tunnels to these host loopback ports.

| Guest | PCI functions | VNC | RDP | SSH |
| --- | --- | ---: | ---: | ---: |
| `win-rtx` | RTX 4060 Laptop `01:00.0` and audio `01:00.1` | 5901 | 13389 | 10022 |
| `win-amd` | Radeon 610M `08:00.0` only | disabled | 23389 | 20022 |

## Check ownership before starting a guest

```sh
vm-doctor
lspci -Dnnk -s 0000:08:
if test -r /proc/fb; then cat /proc/fb; fi
journalctl -b -u vfio-early-win-rtx -u vfio-early-win-amd
journalctl -kb | grep -Ei 'vfio|AMD-Vi|IO_PAGE_FAULT|BAR|framebuffer|reset'
```

Require the declared IDs, complete [IOMMU groups](https://docs.kernel.org/driver-api/vfio.html)
bound to `vfio-pci`, and an empty host framebuffer list. The [7945HX](https://www.amd.com/en/products/processors/laptop/ryzen/7000-series/amd-ryzen-9-7945hx.html)
iGPU is this Lenovo's boot VGA and drives the internal eDP panel. A frozen boot
image is possible. Check for [firmware ROM and framebuffer conflicts](https://wiki.archlinux.org/title/PCI_passthrough_via_OVMF)
if QEMU reports invalid ROM or BAR reservations.

**Never reset bus 08.** The iGPU advertises only `bus` in `reset_method`.
The PSP and USB controllers share that bus even with separate IOMMU groups.
Leave them on the host. Keep reset overrides unset and respect any VFIO
refusal. Do not force resets, rebind host graphics or override ACS.

On this machine, start `win-amd` only once per host boot. A guest reboot
or second launch can produce Code 43. Disabling the adapter before exit
and enabling it after relaunch produced IOMMU page faults. Stop testing
on faults and follow the [host recovery procedure](rar8x.md).

## Diagnose Windows in stages

1. Start one guest at a time. Compare `vm qmp win-amd query-pci` (or
   `win-rtx`) with `pnputil /enum-devices /connected /class Display /drivers`
   inside Windows. Match vendor and device IDs since guest PCI addresses can
   differ. Record the signed OEM or vendor driver version and any
   [Code 43](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/cm-prob-failed-post-start).
   This code alone cannot identify the cause.
2. Select the physical DXGI adapter by ID, exclude software adapters and
   verify a known frame by readback. Record physical output separately by
   checking the active Windows display path and a visible frame number on
   the panel or external monitor. RDP or VNC access alone proves neither.
3. Compare a cold host start, a normal guest reboot and a clean shutdown
   followed by a second start in the same host boot. Repeat the render check
   and inspect both the kernel log and `journalctl -b -u qemu-vm-win-amd`
   or its RTX equivalent. Stop on DMA faults, corrupted output or reset
   failures. Retain the logs and recover through the known-good generation.
4. Once each guest passes alone, run different patterns concurrently. Check
   both readbacks and host SSH while each guest in turn shuts down cleanly
   and starts again. Record any interruption in the other guest.

## Interpreting failures

- **Radeon initialization.** The [Proxmox guide](https://github.com/isc30/ryzen-gpu-passthrough-proxmox)
  uses a VBIOS and, for UEFI output, a GOP ROM on the audio function.
  [7945HX tests on a Minisforum MS-A2](https://williamlam.com/2026/05/esx-passthrough-of-amd-ryzen-integrated-graphics-igpu.html)
  succeeded with Ubuntu on ESX, but Windows 11 still showed Code 43. The tested Lenovo configuration combines its own VBIOS and GOP in a single PCI ROM and does not assign
  AMD audio. Never substitute another board's firmware.
- **Radeon reuse.** A [7950X3D report](https://github.com/paulimfavarato/raphael-igpu-reset-hook)
  for the same `1002:164e` ID describes a white screen and `IO_PAGE_FAULT`
  on the second start despite healthy Windows device status. Its experimental
  host-driver reset hook conflicts with early, exclusive VFIO ownership here.
- **RTX laptop graphics.** [NVIDIA's passthrough guidance](https://nvidia.custhelp.com/app/answers/detail/a_id/5173)
  covers one VM per GeForce GPU and assumes a separate host GPU. This
  headless host falls outside that example. Check notebook drivers, the
  audio function, connector routing and [mobile GPU power or battery dependencies](https://wiki.archlinux.org/title/PCI_passthrough_via_OVMF/Troubleshooting)
  before attributing a black screen or Code 43 to virtualization.
