"""Exclusive access to complete VFIO groups for the lifetime of a VM unit."""

import json
import os
import sys
import time
from pathlib import Path

PCI = Path("/sys/bus/pci/devices")
VFIO = Path("/dev/vfio")
STATE = Path("/run/qemu-pci")


def driver(dev):
    link = dev / "driver"
    return link.resolve(strict=True).name if link.is_symlink() else None


def inspect(spec, pci):
    devices = {item["bdf"]: item for item in spec["pci"]}
    if spec["vfIndex"] is not None:
        pf = pci / spec["pf"]
        vf = (pf / f"virtfn{spec['vfIndex']}").resolve(strict=True)
        if driver(pf) != "i915" or not (vf / "physfn").samefile(pf):
            raise ValueError(f"invalid i915 PF for {vf.name}")
        if vf.name in devices:
            raise ValueError(f"{vf.name}: duplicate device")
        devices[vf.name] = {
            "rom": spec["vfRom"],
            "pcieRootPort": spec.get("vfPcieRootPort", False),
            "properties": {"x-vga": "on"} if spec.get("vfXvga") else {},
        }

    groups = set()
    args = []
    for index, (bdf, item) in enumerate(devices.items(), 1):
        dev = pci / bdf
        if "id" in item:
            actual = ":".join(
                (dev / field).read_text().strip().removeprefix("0x")
                for field in ("vendor", "device")
            )
            if actual != item["id"]:
                raise ValueError(f"{bdf}: expected {item['id']}, found {actual}")
            if (dev / "physfn").is_symlink() or bdf == spec["pf"]:
                raise ValueError(f"{bdf}: reserved for SR-IOV")
        group = (dev / "iommu_group").resolve(strict=True)
        peers = {p.name for p in (group / "devices").iterdir()}
        if not group.name.isdecimal() or bdf not in peers or peers - devices.keys():
            raise ValueError(
                f"{bdf}: incomplete IOMMU group {group.name}: {sorted(peers)}"
            )
        groups.add(group.name)
        bound = driver(dev)
        if bound != "vfio-pci" and (bound or item.get("early", True)):
            raise ValueError(f"{bdf}: expected vfio-pci, found {bound}")
        method = item.get("resetMethod")
        if method and method not in (dev / "reset_method").read_text().split():
            raise ValueError(f"{bdf}: unavailable reset method {method}")
        arg = f"vfio-pci,host={bdf}"
        if rom := item["rom"]:
            if not Path(rom).is_file():
                raise ValueError(f"{bdf}: missing ROM {rom}")
            arg += f",romfile={rom}"
        for key, value in item.get("properties", {}).items():
            arg += f",{key}={value}"
        if item.get("pcieRootPort"):
            port = f"rp{index}"
            args.extend(["-device", f"pcie-root-port,id={port},slot={index},chassis={index}"])
            arg += f",bus={port},addr=0x0"
        args.extend(["-device", arg])
    return groups, args


def prepare(name, spec, gid, pci=PCI, vfio=VFIO, state=STATE):
    groups, args = inspect(spec, pci)
    for lease in state.glob("*.groups"):
        overlap = groups.intersection(json.loads(lease.read_text()))
        if overlap:
            raise ValueError(f"{lease.stem} owns IOMMU group(s) {sorted(overlap)}")

    for item in spec["pci"]:
        dev = pci / item["bdf"]
        if driver(dev) is None and not item["early"]:
            (dev / "driver_override").write_text("vfio-pci\n")
            (pci.parent / "drivers/vfio-pci/bind").write_text(dev.name)
        if driver(dev) != "vfio-pci":
            raise ValueError(f"{dev.name}: VFIO bind failed")
        if method := item["resetMethod"]:
            (dev / "reset_method").write_text(method)

    # ExecStopPost runs on partial startup failure too. Record ownership
    # before granting access so it can always revoke the correct groups.
    (state / f"{name}.groups").write_text(json.dumps(sorted(groups)))
    for group in groups:
        node = vfio / group
        deadline = time.monotonic() + 5
        while not node.exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        os.chown(node, 0, gid)
        node.chmod(0o660)
    path = state / f"{name}.json"
    path.write_text(json.dumps(args))
    path.chmod(0o644)


def release(name, vfio=VFIO, state=STATE):
    lease = state / f"{name}.groups"
    if lease.exists():
        for group in json.loads(lease.read_text()):
            node = vfio / group
            if node.exists():
                node.chmod(0o600)
                os.chown(node, 0, 0)
        lease.unlink()
    (state / f"{name}.json").unlink(missing_ok=True)


if __name__ == "__main__":
    import fcntl
    import grp

    action, guest = sys.argv[1:3]
    try:
        STATE.mkdir(exist_ok=True)
        STATE.chmod(0o755)
        with (STATE / "lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if action == "prepare":
                prepare(
                    guest,
                    json.loads(Path(sys.argv[3]).read_text()),
                    grp.getgrnam(f"qemu-{guest}").gr_gid,
                )
            elif action == "release":
                release(guest)
    except (OSError, ValueError, KeyError) as error:
        sys.exit(f"PCI {action} for {guest}: {error}")
