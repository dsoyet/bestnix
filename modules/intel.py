"""Provision Intel VFs without ever detaching a driver or removing a VF."""

import sys
import time
from pathlib import Path


def driver(device):
    link = device / "driver"
    return link.resolve(strict=True).name if link.exists() else None


def configure(pci, address, count, indices, timeout=30):
    if not 1 <= count <= 7 or not set(indices) <= set(range(count)):
        raise ValueError("Invalid VF count or index")
    pf = pci / "devices" / address
    deadline = time.monotonic() + timeout
    while driver(pf) != "i915" or not (pf / "sriov_totalvfs").exists():
        if time.monotonic() >= deadline:
            raise RuntimeError(f"{address}: timed out waiting for i915 and SR-IOV")
        time.sleep(0.25)

    total = int((pf / "sriov_totalvfs").read_text())
    if count > total:
        raise RuntimeError(f"{address}: requested {count} VFs, only {total} available")
    num = pf / "sriov_numvfs"
    active = int(num.read_text())
    if active not in (0, count):
        raise RuntimeError(
            f"{address}: refusing to resize {active} live VFs, reboot required"
        )

    autoprobe = pf / "sriov_drivers_autoprobe"
    if int(autoprobe.read_text()):
        autoprobe.write_text("0")
        if int(autoprobe.read_text()):
            raise RuntimeError(f"{address}: VF autoprobe still enabled")
    if not active:
        num.write_text(str(count))
        if int(num.read_text()) != count:
            raise RuntimeError(f"{address}: VF creation failed")

    # Inspect every VF before binding any of them. A stale host driver on
    # an existing VF requires operator intervention, even on an unused VF.
    pending = []
    for index in range(count):
        vf = (pf / f"virtfn{index}").resolve(strict=True)
        if vf.samefile(pf) or not (vf / "physfn").samefile(pf):
            raise RuntimeError(f"{vf.name}: invalid VF for {address}")
        current = driver(vf)
        if current not in (None, "vfio-pci"):
            raise RuntimeError(f"{vf.name}: already in use by {current}")
        if index in indices:
            group = (vf / "iommu_group").resolve(strict=True)
            if {p.name for p in (group / "devices").iterdir()} != {vf.name}:
                raise RuntimeError(
                    f"{vf.name}: IOMMU group {group.name} is not isolated"
                )
            if current is None:
                pending.append(vf)

    for vf in pending:
        (vf / "driver_override").write_text("vfio-pci")
        (pci / "drivers/vfio-pci/bind").write_text(vf.name)
        if driver(vf) != "vfio-pci":
            raise RuntimeError(f"{vf.name}: vfio-pci binding failed")
    if driver(pf) != "i915":
        raise RuntimeError(f"{address}: PF lost i915")


if __name__ == "__main__":
    try:
        configure(
            Path("/sys/bus/pci"),
            sys.argv[1],
            int(sys.argv[2]),
            list(map(int, sys.argv[3:])),
        )
    except (OSError, RuntimeError, ValueError) as error:
        sys.exit(f"intel-sriov: {error}")
