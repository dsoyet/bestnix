import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path

from modules import vm


class GuestTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.path = self.base / "qmp.sock"
        self.g = {
            "disk": {"path": str(self.base / "disk"), "format": "qcow2", "sizeGiB": 1},
            "vcpus": 2,
            "sockets": 1,
            "threads": 2,
            "memoryMiB": 256,
            "installISO": None,
            "virtioISO": None,
            "video": True,
            "vncDisplay": None,
            "tpm": True,
            "usb": [],
            "networkArgs": [
                "-netdev",
                "user,id=n",
                "-device",
                "virtio-net-pci,netdev=n",
            ],
            "extraArgs": ["-S"],
        }

    def peer(self, serve):
        if not hasattr(socket, "AF_UNIX"):
            self.skipTest("requires Unix sockets")
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(server.close)
        server.bind(str(self.path))
        server.listen()
        server.settimeout(2)

        def run():
            with server.accept()[0] as connection, connection.makefile("rb") as stream:
                connection.settimeout(2)
                serve(connection, stream)

        thread = threading.Thread(target=run)
        thread.start()
        self.addCleanup(thread.join)

    def test_qmp(self):
        requests = []

        def reply(conn, stream):
            conn.sendall(b'{"QMP": {}}\r\n')
            requests.append(json.loads(stream.readline()))
            conn.sendall(b'{"event":"STOP"}\n{"id":1,"return":{}}\n')
            requests.append(json.loads(stream.readline()))
            conn.sendall(b'{"event":"RESUME"}\n{"id":2,"return":42}\n')

        self.peer(reply)
        self.assertEqual(vm.qmp(self.path, "test", {"foo": 42}), 42)
        self.assertEqual(
            requests,
            [
                {"execute": "qmp_capabilities", "arguments": {}, "id": 1},
                {"execute": "test", "arguments": {"foo": 42}, "id": 2},
            ],
        )

    def test_error(self):
        def serve(conn, stream):
            conn.sendall(b'{"QMP":{}}\n')
            stream.readline()
            conn.sendall(b'{"id":1,"error":{"class":"GenericError"}}\n')

        self.peer(serve)
        with self.assertRaisesRegex(RuntimeError, "GenericError"):
            vm.qmp(self.path, "query-status")

    def test_bad_greeting(self):
        self.peer(lambda conn, stream: conn.sendall(b"{}\n"))
        with self.assertRaisesRegex(ConnectionError, "greeting"):
            vm.qmp(self.path, "query-status")

    def test_timeout(self):
        self.peer(lambda conn, stream: time.sleep(0.2))
        with self.assertRaises(TimeoutError):
            vm.qmp(self.path, "query-status", timeout=0.05)

    def test_args(self):
        self.g.update(vncDisplay=4, installISO="/cd1.iso", virtioISO="/cd2.iso")
        args = vm.qemu_args(
            "test", self.g, self.base, self.base, "/code", ["-device", "vfio-pci"]
        )
        self.assertIn("127.0.0.1:4", args)
        self.assertIn("cpus=2,sockets=1,cores=1,threads=2", args)
        self.assertEqual(args[-3:], ["-device", "vfio-pci", "-S"])
        self.assertNotIn("-daemonize", args)
        self.assertEqual(sum("media=cdrom" in arg for arg in args), 2)

    @unittest.skipUnless(shutil.which("qemu-img"), "requires qemu-img")
    def test_overlay(self):
        disk = self.g["disk"]
        vm.create_disk(disk)
        base = Path(disk["path"])
        disk.update(base=str(base), path=str(self.base / "overlay"))
        with self.assertRaises(ValueError):
            vm.create_disk(disk)
        base.chmod(0o444)
        vm.create_disk(disk)
        template = self.base / "template"
        template.write_bytes(b"123")
        vm.prepare(self.g, self.base, template, template)
        disk["base"] = None
        with self.assertRaises(ValueError):
            vm.prepare(self.g, self.base, template, template)

    @unittest.skipUnless(shutil.which("qemu-img"), "requires qemu-img")
    def test_persistence(self):
        template = self.base / "template"
        template.write_bytes(b"123")
        disk = self.g["disk"]
        with self.assertRaises(ValueError):
            vm.prepare(self.g, self.base, template, template)
        for fmt in ("raw", "qcow2"):
            disk.update(format=fmt, path=str(self.base / fmt))
            vm.create_disk(disk)
            with self.assertRaises(FileExistsError):
                vm.create_disk(disk)
            vm.prepare(self.g, self.base, template, template)
            variables = self.base / "OVMF_VARS.fd"
            tpm = self.base / "tpm" / "state"
            variables.write_bytes(b"456")
            tpm.write_bytes(b"saved")
            vm.prepare(self.g, self.base, template, template)
            self.assertEqual(variables.read_bytes(), b"456")
            self.assertEqual(tpm.read_bytes(), b"saved")

    @unittest.skipUnless(
        shutil.which("qemu-system-x86_64") and shutil.which("qemu-img"),
        "requires QEMU with TCG",
    )
    def test_tcg(self):
        if not hasattr(socket, "AF_UNIX"):
            self.skipTest("requires Unix sockets")
        vm.create_disk(self.g["disk"])
        self.g["threads"] = 1
        code = os.environ.get("OVMF_CODE")
        self.g["tpm"] = bool(shutil.which("swtpm"))
        for key in ("installISO", "virtioISO"):
            image = self.base / key
            image.write_bytes(bytes(2048))
            self.g[key] = str(image)
        if code:
            vm.prepare(self.g, self.base, Path(code), Path(os.environ["OVMF_VARS"]))
        args = vm.qemu_args("test", self.g, self.base, self.base, code, [])
        args[args.index("host")] = "max"
        args[args.index("-machine") + 1] = "q35,accel=tcg,smm=on"
        if not code:
            # Keep the smoke test usable with only the stock SeaBIOS installed.
            first = args.index("-drive")
            del args[first : first + 4]
        if self.g["tpm"]:
            (self.base / "tpm").mkdir(exist_ok=True)
            vm.start_tpm(self.base, self.base)
        proc = subprocess.Popen(args)
        try:
            deadline = time.monotonic() + 10
            while (
                not self.path.exists()
                and proc.poll() is None
                and time.monotonic() < deadline
            ):
                time.sleep(0.02)
            self.assertFalse(vm.qmp(self.path, "query-status")["running"])
            vm.qmp(self.path, "cont")
            self.assertTrue(vm.qmp(self.path, "query-status")["running"])
            vm.qmp(self.path, "system_reset")
            vm.qmp(self.path, "stop")
            vm.qmp(self.path, "system_powerdown")
            vm.qmp(self.path, "quit")
            self.assertEqual(proc.wait(timeout=5), 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    unittest.main()
