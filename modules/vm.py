"""Small systemd/QMP front end. The inventory is immutable and built by Nix."""

import argparse
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

RUN = Path("/run/qemu-vms")


def qmp(path, command, arguments=None, timeout=5):
    """Run one command within one deadline, including negotiation and events."""
    deadline = time.monotonic() + timeout
    buffer = bytearray()
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:

        def bound():
            left = deadline - time.monotonic()
            if left <= 0:
                raise TimeoutError("QMP timeout")
            sock.settimeout(left)

        def receive():
            bound()
            while b"\n" not in buffer:
                bound()
                chunk = sock.recv(65536)
                if not chunk:
                    raise ConnectionError("QMP disconnected")
                buffer.extend(chunk)
                if len(buffer) > 16 * 1024 * 1024:
                    raise ValueError("Oversized QMP response")
            end = buffer.index(b"\n") + 1
            message = json.loads(buffer[:end])
            del buffer[:end]
            if not isinstance(message, dict):
                raise ConnectionError("Invalid QMP message")
            return message

        def execute(seq, cmd, args):
            request = {"id": seq, "execute": cmd, "arguments": args}
            bound()
            sock.sendall(json.dumps(request).encode() + b"\r\n")
            while True:
                reply = receive()
                if "event" in reply:
                    continue
                if reply.get("id") != seq:
                    raise ValueError(f"Unexpected QMP reply: {reply}")
                if "error" in reply:
                    raise RuntimeError(f"QMP: {reply['error']}")
                if "return" not in reply:
                    raise ValueError("Missing QMP result")
                return reply["return"]

        bound()
        sock.connect(str(path))
        if not isinstance(receive().get("QMP"), dict):
            raise ConnectionError("Missing QMP greeting")
        execute(1, "qmp_capabilities", {})
        return execute(2, command, arguments or {})


def initialize(path, writer):
    """Publish complete files without replacing anything, even on racing starts."""
    if path.is_symlink() or path.exists():
        raise FileExistsError(str(path))
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        temporary = Path(directory) / "new"
        writer(temporary)
        os.link(temporary, path)


def image_info(path):
    return json.loads(
        subprocess.check_output(["qemu-img", "info", "--output=json", path])
    )


def check_base(base):
    path = Path(base)
    check_file(path)
    if path.resolve() != path or path.stat().st_mode & 0o222:
        raise ValueError(f"Expected a read-only base: {path}")
    info = image_info(path)
    if info["format"] != "qcow2" or "backing-filename" in info:
        raise ValueError(f"Expected standalone QCOW2: {path}")


def create_disk(disk):
    path = Path(disk["path"])
    base = disk.get("base")
    if base:
        check_base(base)
    options = ["-F", "qcow2", "-b", base] if base else []
    size = [] if base else [f"{disk['sizeGiB']}G"]
    initialize(
        path,
        lambda p: subprocess.run(
            ["qemu-img", "create", "-f", disk["format"], *options, p, *size],
            check=True,
        ),
    )


def check_file(path, writable=False):
    if not path.is_file() or not os.access(path, os.R_OK):
        raise ValueError(f"Missing or unreadable file: {path}")
    if writable and (
        not os.access(path, os.W_OK)
        or path.resolve() != path
        or path.stat().st_nlink != 1
        or path.is_relative_to("/nix/store")
    ):
        raise ValueError(f"Unsafe or unwritable file: {path}")


def prepare(g, state, firmware, template):
    disk = g["disk"]
    image = Path(disk["path"])
    check_file(image, True)
    info = image_info(image)
    base = disk.get("base")
    if info["format"] != disk["format"] or info.get("backing-filename") != base:
        raise ValueError(f"Unexpected image format or backing file: {image}")
    if base:
        if info.get("backing-filename-format") != "qcow2":
            raise ValueError(f"Unexpected backing format: {image}")
        check_base(base)
    if not info["virtual-size"]:
        raise ValueError(f"Empty disk: {image}")
    check_file(firmware)
    check_file(template)
    for iso in [g["installISO"], g["virtioISO"]]:
        if iso:
            check_file(Path(iso))
    variables = state / "OVMF_VARS.fd"
    if not variables.exists():
        initialize(variables, lambda p: shutil.copyfile(template, p))
    check_file(variables, True)
    if variables.stat().st_size != template.stat().st_size:
        raise ValueError(f"OVMF VARS size mismatch: {variables}")
    if g["tpm"]:
        (state / "tpm").mkdir(mode=0o700, exist_ok=True)


def qemu_args(name, g, state, runtime, firmware, pci):
    disk = g["disk"]
    cores = g["vcpus"] // (g["sockets"] * g["threads"])
    args = [
        "qemu-system-x86_64",
        "-name",
        name,
        "-nodefaults",
        "-machine",
        "q35,accel=kvm,smm=on",
        "-cpu",
        "host",
        "-smp",
        f"cpus={g['vcpus']},sockets={g['sockets']},cores={cores},threads={g['threads']}",
        "-m",
        str(g["memoryMiB"]),
        "-display",
        "none",
        "-qmp",
        f"unix:{runtime}/qmp.sock,server=on,wait=off",
        "-drive",
        f"if=pflash,format=raw,unit=0,readonly=on,file={firmware}",
        "-drive",
        f"if=pflash,format=raw,unit=1,file={state}/OVMF_VARS.fd",
        "-drive",
        f"if=none,id=system,format={disk['format']},file={disk['path']}",
        "-device",
        "virtio-blk-pci,drive=system,bootindex=1",
        "-boot",
        "menu=on",
    ]
    for i, iso in enumerate((g["installISO"], g["virtioISO"])):
        if iso:
            args += [
                "-drive",
                f"if=none,id=cd{i},media=cdrom,format=raw,readonly=on,file={iso}",
                "-device",
                f"ide-cd,bus=ide.{i},drive=cd{i},bootindex={i + 2}",
            ]
    if g["video"]:
        args += ["-device", "VGA"]
    if g["vncDisplay"] is not None:
        args += ["-vnc", f"127.0.0.1:{g['vncDisplay']}"]
    if g["tpm"]:
        args += [
            "-chardev",
            f"socket,id=chrtpm,path={runtime}/tpm.sock",
            "-tpmdev",
            "emulator,id=tpm0,chardev=chrtpm",
            "-device",
            "tpm-tis,tpmdev=tpm0",
        ]
    if g["usb"]:
        args += ["-device", "qemu-xhci,id=xhci"]
    for device in g["usb"]:
        vendor, product = device["id"].split(":")
        args += [
            "-device",
            (
                f"usb-host,bus=xhci.0,hostbus={device['bus']},hostport={device['port']},"
                f"vendorid=0x{vendor},productid=0x{product}"
            ),
        ]
    return args + g["networkArgs"] + pci + g["extraArgs"]


def start_tpm(state, runtime):
    subprocess.run(
        [
            "swtpm",
            "socket",
            "--tpm2",
            "--terminate",
            "--daemon",
            "--tpmstate",
            f"dir={state}/tpm",
            "--ctrl",
            f"type=unixio,path={runtime}/tpm.sock",
        ],
        check=True,
    )


def shutdown(path, pid, seconds):
    deadline = time.monotonic() + seconds
    try:
        qmp(path, "system_powerdown", timeout=min(seconds, 5))
    except (ValueError, OSError, RuntimeError) as error:
        print(f"QMP powerdown failed: {error}", file=sys.stderr)
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return
        time.sleep(0.2)
    print("Guest shutdown timeout, systemd will send SIGTERM", file=sys.stderr)


def main():
    import pwd

    inventory = json.loads(Path(sys.argv[1]).read_text())
    guests = inventory["vms"]
    parser = argparse.ArgumentParser(prog="vm")
    parser.add_argument(
        "action",
        choices=[
            "list",
            "init",
            "args",
            "status",
            "start",
            "stop",
            "reset",
            "qmp",
            "_prepare",
            "_ready",
            "_launch",
            "_shutdown",
        ],
    )
    parser.add_argument("name", nargs="?", choices=guests)
    parser.add_argument("command", nargs="?")
    parser.add_argument("arguments", nargs="?", type=json.loads)
    options = parser.parse_args(sys.argv[2:])
    name, action = options.name, options.action
    if action == "list" and not name:
        for guest in guests:
            print(
                guest,
                subprocess.run(
                    ["systemctl", "is-active", f"qemu-vm-{guest}.service"],
                    check=False,
                    stdout=subprocess.PIPE,
                    text=True,
                ).stdout.strip(),
            )
        return
    if not name or action == "list" or bool(options.command) != (action == "qmp"):
        parser.error("Expected ACTION NAME or qmp NAME COMMAND [JSON_OBJECT]")
    g = guests[name]
    unit = f"qemu-vm-{name}.service"
    user = f"qemu-{name}"
    state, runtime = Path(inventory["stateRoot"]) / name, RUN / name
    path = runtime / "qmp.sock"
    if action in ("start", "stop", "status"):
        os.execvp("systemctl", ["systemctl", action, unit])
    if action in ("qmp", "reset"):
        if options.arguments is not None and not isinstance(options.arguments, dict):
            parser.error("QMP arguments must be an object")
        result = qmp(path, options.command or "system_reset", options.arguments)
        print(json.dumps(result, indent=2))
        return
    if action == "init" and os.geteuid() == 0:
        os.execvp(
            "setpriv",
            [
                "setpriv",
                "--reuid",
                user,
                "--regid",
                user,
                "--clear-groups",
                "--",
                sys.executable,
                "-I",
                *sys.argv,
            ],
        )
    if action != "args" and os.geteuid() != pwd.getpwnam(user).pw_uid:
        raise PermissionError(f"Must run as {user}")
    if action == "init":
        os.umask(0o077)
        create_disk(g["disk"])
        return
    if action == "_shutdown":
        if os.environ.get("MAINPID"):
            shutdown(path, int(os.environ["MAINPID"]), g["shutdownTimeout"])
        return
    if action == "_prepare":
        prepare(g, state, Path(inventory["firmware"]), Path(inventory["variables"]))
        return
    if action == "_ready":
        deadline = time.monotonic() + 30
        while True:
            try:
                # QEMU can open the socket before VFIO finishes pinning guest RAM.
                qmp(path, "query-status", timeout=deadline - time.monotonic())
                return
            except (FileNotFoundError, ConnectionRefusedError):
                if time.monotonic() >= deadline:
                    raise TimeoutError("Waiting for QMP") from None
                time.sleep(0.1)
    pci = []
    if g["hasPCI"]:
        pci = json.loads(Path(f"/run/qemu-pci/{name}.json").read_text())
        if not pci:
            raise ValueError("No prepared VFIO devices")
    firmware = Path(inventory["firmware"])
    args = qemu_args(name, g, state, runtime, firmware, pci)
    if action == "args":
        print(json.dumps(args, indent=2))
        return
    if g["tpm"]:
        start_tpm(state, runtime)
    os.execvp(args[0], args)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"vm: {error}")
