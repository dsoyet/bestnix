"""Read-only host and assignment inventory."""

import json
import os
import subprocess
import sys
from pathlib import Path

PCI = Path("/sys/bus/pci/devices")


def read(path):
    try:
        return path.read_text().strip()
    except OSError:
        return "-"


def link(path):
    return path.resolve().name if path.exists() else "-"


def run(*cmd):
    try:
        result = subprocess.run(
            cmd, check=False, timeout=8, capture_output=True, text=True
        )
        return (result.stdout or result.stderr).strip() or f"exit {result.returncode}"
    except (OSError, subprocess.TimeoutExpired) as error:
        return str(error)


def assignments(inventory):
    claims = {}
    for lease in Path("/run/qemu-pci").glob("*.groups"):
        try:
            for group in json.loads(lease.read_text()):
                claims.setdefault(group, set()).add(lease.stem)
        except (OSError, ValueError) as error:
            print("Unreadable lease", lease, error)
    for name, guest in inventory["guests"].items():
        print(
            name,
            run("systemctl", "is-active", f"qemu-vm-{name}"),
            "QMP",
            run("vm", "qmp", name, "query-status"),
        )
        devices = {d["bdf"]: d["id"] for d in guest["pci"]}
        if guest["vfIndex"] is not None:
            devices[link(PCI / inventory["pf"] / f"virtfn{guest['vfIndex']}")] = None
        for bdf, expected in devices.items():
            dev = PCI / bdf
            group = dev / "iommu_group"
            actual = ":".join(
                read(dev / k).removeprefix("0x") for k in ("vendor", "device")
            )
            print(name, bdf, actual, "driver", link(dev / "driver"))
            if expected and actual != expected:
                print("ID mismatch, expected", expected)
            if not group.exists():
                print("Missing device or IOMMU group", bdf)
                continue
            claims.setdefault(link(group), set()).add(name)
            missing = {p.name for p in (group / "devices").iterdir()} - devices.keys()
            if missing:
                print("Unassigned group members", sorted(missing))
    conflicts = {g: sorted(names) for g, names in claims.items() if len(names) > 1}
    print("IOMMU group conflicts", conflicts)


def main():
    flags = set(read(Path("/proc/cpuinfo")).split())
    print(
        "Kernel",
        os.uname().release,
        "CPU",
        sorted(flags & {"vmx", "svm"}),
        "KVM device",
        Path("/dev/kvm").is_char_device(),
    )
    print(
        "IOMMUs",
        [p.name for p in Path("/sys/class/iommu").glob("*")],
        "groups",
        len(list(Path("/sys/kernel/iommu_groups").glob("*"))),
    )
    print(
        "Loaded i915",
        read(Path("/sys/module/i915/version")),
        "srcversion",
        read(Path("/sys/module/i915/srcversion")),
    )
    print(
        "Installed i915",
        run("modinfo", "-n", "i915"),
        run("modinfo", "-F", "version", "i915"),
    )
    print(run("lspci", "-Dnn"))
    for dev in sorted(PCI.glob("*")):
        print(
            dev.name,
            "group",
            link(dev / "iommu_group"),
            "driver",
            link(dev / "driver"),
            "reset",
            (dev / "reset").exists(),
            read(dev / "reset_method"),
        )
        if (dev / "sriov_totalvfs").exists():
            print(
                "  PF enabled/total",
                read(dev / "sriov_numvfs"),
                read(dev / "sriov_totalvfs"),
                "autoprobe",
                read(dev / "sriov_drivers_autoprobe"),
                {p.name: link(p) for p in dev.glob("virtfn*")},
            )
    assignments(json.loads(Path(sys.argv[1]).read_text()))


if __name__ == "__main__":
    main()
