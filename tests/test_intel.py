import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from modules.intel import configure


class IntelSriov(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.pci = Path(tmp.name)
        self.pf = self.pci / "devices/pf0"
        self.pf.mkdir(parents=True)
        i915 = self.pci / "drivers/i915"
        i915.mkdir(parents=True)
        (self.pf / "driver").symlink_to(i915, target_is_directory=True)
        self.vfio = self.pci / "drivers/vfio-pci"
        self.vfio.mkdir()
        (self.pf / "sriov_totalvfs").write_text("2")
        self.autoprobe = self.pf / "sriov_drivers_autoprobe"
        self.autoprobe.write_text("1")
        self.num = self.pf / "sriov_numvfs"
        self.num.write_text("0")

    def add_vf(self, index, bdf):
        vf = self.pci / "devices" / bdf
        vf.mkdir()
        (vf / "physfn").symlink_to(self.pf, target_is_directory=True)
        (self.pf / f"virtfn{index}").symlink_to(vf, target_is_directory=True)
        members = vf / "iommu_group/devices"
        members.mkdir(parents=True)
        (members / bdf).touch()
        return vf

    def run_service(self):
        configure(self.pci, self.pf.name, 2, [1], timeout=0)

    def test_create_bind_once(self):
        write = Path.write_text

        def write_sysfs(path, value):
            if path == self.num:
                self.assertEqual(self.autoprobe.read_text(), "0")
                self.add_vf(0, "slot-a")
                self.assigned = self.add_vf(1, "slot-z")
            if path == self.vfio / "bind":
                self.assertEqual(value, self.assigned.name)
                self.assertEqual(
                    (self.assigned / "driver_override").read_text(), "vfio-pci"
                )
                (self.assigned / "driver").symlink_to(
                    self.vfio, target_is_directory=True
                )
            return write(path, value)

        with patch.object(Path, "write_text", write_sysfs):
            self.run_service()
        self.assertEqual(self.num.read_text(), "2")
        self.assertFalse((self.pf / "driver_override").exists())
        self.assertFalse((self.pf / "virtfn0/driver_override").exists())
        self.assertTrue((self.assigned / "driver").samefile(self.vfio))
        with patch.object(Path, "write_text", side_effect=AssertionError):
            self.run_service()

    def test_no_resize_or_overcommit(self):
        self.num.write_text("1")
        with self.assertRaisesRegex(RuntimeError, "refusing to resize"):
            self.run_service()
        with self.assertRaisesRegex(RuntimeError, "only 2"):
            configure(self.pci, self.pf.name, 3, [])
        self.assertEqual(self.num.read_text(), "1")

    def test_missing_pf(self):
        with self.assertRaisesRegex(RuntimeError, "waiting for i915"):
            configure(self.pci, "absent", 1, [], timeout=0)

    def test_reject_pf_alias(self):
        self.num.write_text("2")
        (self.pf / "virtfn0").symlink_to(self.pf, target_is_directory=True)
        with self.assertRaisesRegex(RuntimeError, "invalid VF"):
            self.run_service()
        self.assertFalse((self.pf / "driver_override").exists())

    def test_unassigned_group_checked_before_binding(self):
        self.num.write_text("2")
        assigned = self.add_vf(0, "slot-a")
        unused = self.add_vf(1, "slot-z")
        (unused / "iommu_group/devices/peer").touch()
        with self.assertRaisesRegex(RuntimeError, "IOMMU group"):
            configure(self.pci, self.pf.name, 2, [0])
        self.assertFalse((assigned / "driver_override").exists())

    def test_shared_group_and_failed_probe(self):
        self.num.write_text("2")
        self.add_vf(0, "slot-a")
        vf = self.add_vf(1, "slot-z")
        peer = vf / "iommu_group/devices/peer"
        peer.touch()
        with self.assertRaisesRegex(RuntimeError, "IOMMU group"):
            self.run_service()
        self.assertFalse((vf / "driver_override").exists())
        peer.unlink()
        with self.assertRaisesRegex(RuntimeError, "binding failed"):
            self.run_service()
