import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from modules import pci


class VFIO(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bus = self.root / "devices"
        self.members = self.root / "23/devices"
        self.vfio = self.root / "vfio"
        self.state = self.root / "run"
        self.driver = self.root / "drivers/vfio-pci"
        for directory in (self.members, self.vfio, self.state, self.driver):
            directory.mkdir(parents=True)
        self.node = self.vfio / "23"
        self.node.touch()
        self.spec = {"pf": None, "pci": [], "vfIndex": None}
        for name in ("gpu.0", "gpu.1"):
            dev = self.bus / name
            dev.mkdir(parents=True)
            (dev / "vendor").write_text("0x1234\n")
            (dev / "device").write_text("0xabcd\n")
            (dev / "iommu_group").symlink_to(self.members.parent, True)
            (self.members / name).symlink_to(dev, True)
            (dev / "driver").symlink_to(self.driver, True)
            self.spec["pci"].append(
                {
                    "bdf": name,
                    "id": "1234:abcd",
                    "early": True,
                    "resetMethod": None,
                    "rom": None,
                }
            )
        # Never change actual ownership in these tests.
        chown = patch.object(os, "chown", create=True)
        self.chown = chown.start()
        self.addCleanup(chown.stop)

    def prepare(self, name="win"):
        pci.prepare(name, self.spec, 123, self.bus, self.vfio, self.state)

    def test_multifunction_and_live_group_exclusion(self):
        rom = self.root / "test.rom"
        rom.touch()
        self.spec["pci"][0].update(rom=str(rom), properties={"multifunction": "on"})
        self.prepare()
        self.chown.assert_called_once_with(self.node, 0, 123)
        self.assertEqual(
            json.loads((self.state / "win.json").read_text()),
            [
                "-device",
                f"vfio-pci,host=gpu.0,romfile={rom},multifunction=on",
                "-device",
                "vfio-pci,host=gpu.1",
            ],
        )
        with self.assertRaisesRegex(ValueError, "owns IOMMU"):
            self.prepare("other")
        pci.release("other", self.vfio, self.state)
        self.chown.assert_called_once()
        pci.release("win", self.vfio, self.state)
        self.chown.assert_called_with(self.node, 0, 0)
        self.prepare("other")

    def test_dedicated_root_port(self):
        self.spec["pci"][0]["pcieRootPort"] = True
        _, args = pci.inspect(self.spec, self.bus)
        self.assertEqual(args[1::2], [
            "pcie-root-port,id=rp1,slot=1,chassis=1",
            "vfio-pci,host=gpu.0,bus=rp1,addr=0x0",
            "vfio-pci,host=gpu.1",
        ])

    def test_identity_group_and_driver_checked_before_changes(self):
        self.spec["pci"][0]["bdf"] = "absent"
        with self.assertRaises(FileNotFoundError):
            self.prepare()
        self.spec["pci"][0]["bdf"] = "gpu.0"
        self.spec["pci"].pop()
        with self.assertRaisesRegex(ValueError, "incomplete IOMMU"):
            self.prepare()
        (self.members / "gpu.1").unlink()
        gpu = self.bus / "gpu.0"
        (gpu / "driver").unlink()
        with self.assertRaisesRegex(ValueError, "expected vfio-pci"):
            self.prepare()
        self.spec["pci"][0].update(early=False, id="aaaa:bbbb")
        with self.assertRaisesRegex(ValueError, "found 1234:abcd"):
            self.prepare()
        self.assertFalse((gpu / "driver_override").exists())
        self.chown.assert_not_called()

    def test_late_binding_verified_and_reset_opt_in(self):
        gpu = self.bus / "gpu.0"
        (gpu / "driver").unlink()
        (gpu / "reset_method").write_text("flr bus")
        self.spec["pci"][0].update(early=False, resetMethod="flr")
        with self.assertRaisesRegex(ValueError, "bind failed"):
            self.prepare()
        self.assertEqual((gpu / "driver_override").read_text(), "vfio-pci\n")
        self.assertEqual((self.driver / "bind").read_text(), "gpu.0")
        (gpu / "driver").symlink_to(self.driver, True)
        self.prepare()
        self.assertEqual((gpu / "reset_method").read_text(), "flr")

    def test_vf_resolved_and_pf_retained(self):
        pf = self.bus / "pf"
        vf = self.bus / "gpu.1"
        pf.mkdir()
        i915 = self.root / "drivers/i915"
        i915.mkdir()
        (pf / "driver").symlink_to(i915, True)
        (pf / "virtfn0").symlink_to(vf, True)
        (vf / "physfn").symlink_to(pf, True)
        with self.assertRaisesRegex(ValueError, "reserved"):
            self.prepare()
        (self.members / "gpu.0").unlink()
        self.spec.update(pci=[], vfIndex=0, vfRom=None, pf="pf")
        self.prepare()
        self.assertEqual(pci.driver(pf), "i915")
        self.assertIn("host=gpu.1", (self.state / "win.json").read_text())
