import asyncio
import io
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock

from windows.me4p import APIS, FAULT, Metrics, Run, compare, overlap


class Acceptance(unittest.TestCase):
    def test_distinguish_guest_reboot_and_process_replacement(self):
        before = {n: {"boot": 10, "pid": n + 1, "sid": str(n), "key": str(n)} for n in range(7)}
        after = {**before, 1: dict(before[1], boot=11)}
        compare(before, after, [1], False)
        with self.assertRaisesRegex(RuntimeError, "PID"):
            compare(before, after, [1], True)
        after[1]["pid"] = 20
        compare(before, after, [1], True)
        after[4] = dict(before[4], boot=12)
        with self.assertRaisesRegex(RuntimeError, "VF4"):
            compare(before, after, [1], True)

    def test_require_all_apis_and_matching_adapter(self):
        results = Metrics(7)
        batch = {
            "ok": True,
            "seed": 7,
            "luid": "0123456789abcdef",
            "start_ms": 20,
            "end_ms": 30,
            "rounds": 500,
            "elapsed_ms": 10,
            "mean_ms": 0.02,
            "p95_ms": 0.03,
            "p99_ms": 0.05,
            "total_mean_ms": 0.02,
            "total_p95_ms": 0.03,
            "total_p99_ms": 0.05,
        }
        for api in APIS[:-1]:
            results.add(dict(batch, api=api))
        with self.assertRaisesRegex(RuntimeError, "Incomplete"):
            results.finish(500)
        with self.assertRaisesRegex(RuntimeError, "Adapter"):
            results.add(dict(batch, api=APIS[-1], luid="9999999999999999"))
        results.add(dict(batch, api=APIS[-1]))
        self.assertEqual(results.finish(500)["VulkanRaster"]["rounds_s"], 50000)

    def test_clock_uncertainty_reduces_common_interval(self):
        guests = {n: {"offset_min": 100, "offset_max": 150} for n in range(7)}
        rows = {n: {api: {"start_ms": 0, "end_ms": 200} for api in APIS} for n in guests}
        self.assertEqual(overlap(rows, guests), 150)
        rows[5]["VulkanRaster"]["start_ms"] = 170
        self.assertLess(overlap(rows, guests), 0)

    def test_kernel_faults_exclude_expected_vf_flr(self):
        for line in (
            "DMAR: [DMA Read NO_PASID] Request device [00:02.1] fault addr",
            "i915 0000:00:02.0: GPU HANG",
            "GT0: GuC reset failed",
        ):
            self.assertRegex(line, FAULT)
        for line in (
            "i915 0000:00:02.0: VF1 FLR",
            "vfio-pci 0000:00:02.1: reset done",
            "iommu: Default domain type: Translated",
        ):
            self.assertNotRegex(line, FAULT)


class Cancellation(unittest.IsolatedAsyncioTestCase):
    async def test_render_failure_stops_other_streams(self):
        args = SimpleNamespace(host_keys="", guest_keys="", host="root@me4p", seconds=1800)
        run = Run(args, io.StringIO())
        ended = set()

        async def probe(n, *unused):
            try:
                if n == 1:
                    await asyncio.sleep(0)
                    raise RuntimeError("pixel mismatch")
                await asyncio.Event().wait()
            finally:
                ended.add(n)

        run.probe = probe
        run.signal = AsyncMock()
        run.engines = AsyncMock()
        run.emit = Mock()
        with self.assertRaises(ExceptionGroup) as caught:
            await asyncio.wait_for(run.load(dict.fromkeys(range(7), {"offset_min": 0, "offset_max": 3000})), timeout=2)
        self.assertIn("pixel mismatch", repr(caught.exception))
        self.assertEqual(ended, set(range(7)))
        run.signal.assert_awaited_once()
