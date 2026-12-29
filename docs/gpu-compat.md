# GPU passthrough on rar8x

Keep wired SSH and the [single-GPU recovery UKI](rar8x.md) and closure available. Confirm
BootNext before each managed host reboot. The [site configuration](../hosts/amd-site.nix)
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
