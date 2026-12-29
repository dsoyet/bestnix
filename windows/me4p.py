# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Opt-in Windows VF acceptance from a workstation with pinned SSH host keys."""

import argparse
import asyncio
import base64
import json
import math
import os
import re
import shlex
import subprocess
import sys
import time
from contextlib import asynccontextmanager
from pathlib import Path
from uuid import uuid4

FLEET = range(7)
APIS = ("D3D11", "D3D12", "VulkanBuffer", "VulkanRaster")
PCI = "8086:a7a0"
PIPE = asyncio.subprocess.PIPE

# Read PnP independently of DXGI so a driver failure still has evidence.
WINDOWS = r"""
$ErrorActionPreference='Stop'
$os = Get-CimInstance Win32_OperatingSystem
$boot = Get-WinEvent -LogName System -FilterXPath "*[System[Provider[@Name='Microsoft-Windows-Kernel-General'] and EventID=12]]" -MaxEvents 1
$pending = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
$build = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$dev = Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" | Where-Object DeviceID -like 'PCI\VEN_8086&DEV_A7A0*'
$drv = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" | Where-Object DeviceID -like 'PCI\VEN_8086&DEV_A7A0*'
[ordered]@{
    name=$env:COMPUTERNAME; boot=$boot.RecordId
    pending=$pending; build="$($build.CurrentBuild).$($build.UBR)"
    uptime=[long]((Get-Date)-$os.LastBootUpTime).TotalSeconds
    sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    key=(Get-FileHash "$env:ProgramData\ssh\ssh_host_ed25519_key.pub").Hash
    gpu=$dev.Name; device=$dev.DeviceID; code=$dev.ConfigManagerErrorCode
    driver=$drv.DriverVersion; provider=$drv.DriverProviderName; signed=$drv.IsSigned; inf=$drv.InfName
    clock=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
} | ConvertTo-Json -Compress
"""
ENGINES = r"""
$ErrorActionPreference='Stop'
$active = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine |
Where-Object UtilizationPercentage -gt 0 |
Select-Object Name,UtilizationPercentage
ConvertTo-Json -InputObject @($active) -Compress
"""
HOST = r"""
set -eu
test "$(hostname)" = me4p
pf=/sys/bus/pci/devices/0000:00:02.0
test "$pf/driver" -ef /sys/bus/pci/drivers/i915
test "$(cat "$pf/sriov_numvfs")" = 7
cat /proc/sys/kernel/random/boot_id
"""
INVENTORY = r"""
for n in 0 1 2 3 4 5 6; do
    vm=win-vf$n
    vf=$(readlink -e "$pf/virtfn$n")
    group=$(readlink -e "$vf/iommu_group")
    test "$vf/physfn" -ef "$pf"
    test "$(ls "$group/devices")" = "$(basename "$vf")"
    test "$vf/driver" -ef /sys/bus/pci/drivers/vfio-pci
    pid=$(systemctl show -p MainPID --value "qemu-vm-$vm")
    echo "$n $(basename "$vf") $(basename "$group") $pid"
    if [ "$pid" != 0 ]; then
        cat "/run/qemu-pci/$vm.groups"
        echo
        vm qmp "$vm" query-status | tr -d '\n'
        echo
        vm qmp "$vm" query-kvm | tr -d '\n'
        echo
    fi
done
"""
SAMPLE = r"""
awk '/MemAvailable:|Mlocked:|Unevictable:/{printf "%s%s ",$1,$2}' /proc/meminfo
df --output=avail -B1 /var/lib/qemu | tail -1
head -1 /proc/stat
du -s -B1 /var/lib/qemu/win-vf*
echo telemetry
cat /proc/loadavg
gt=/sys/kernel/debug/dri/0000:00:02.0/gt0
for f in "$gt/uc/guc_info" "$gt/iov/adverse_events" /sys/class/drm/card*/engine/*/busy; do
    if test -r "$f"; then echo "$f"; head -40 "$f"; fi
done
"""
FAULT = re.compile(
    r"DMAR.*\b(fault|error)|IOMMU.*\bfault|GPU HANG|"
    r"\bGuC\b.*\b(error|fail|timeout|timed out|reset|hang|crash|unresponsive)|"
    r"i915 .*00:02\.0.*(resetting (chip|gpu|gt)|PF reset|\*ERROR\*)|"
    r"vfio.*(DMA_MAP.*fail|IOMMU.*error)|oom-kill:",
    re.IGNORECASE,
)


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def ms():
    return time.time_ns() // 1_000_000


def ps(command):
    data = base64.b64encode(command.encode("utf-16le")).decode()
    return f"powershell.exe -NoProfile -NonInteractive -EncodedCommand {data}"


def valid_driver(row, n):
    return (
        row["name"] == f"ME4P-VF{n}"
        and row["code"] == 0
        and row["signed"] is True
        and (row["provider"] or "").startswith("Intel")
        and bool(row["driver"])
    )


def inventory(lines):
    lines = iter(lines)
    result = {}
    for i in FLEET:
        n, bdf, group, pid = next(lines).split()
        require(int(n) == i, "Invalid VF inventory")
        row = result[i] = {"bdf": bdf, "group": group, "pid": int(pid)}
        if row["pid"]:
            lease, status, kvm = [json.loads(next(lines)) for _ in range(3)]
            row.update(lease=lease, qmp=status, kvm=kvm)
            require(lease == [group], f"VF{i} lease mismatch")
    require(len({r["group"] for r in result.values()}) == 7, "Shared IOMMU groups")
    return result


def compare(before, after, targets, power):
    for n, old in before.items():
        new = after[n]
        require(old["key"] == new["key"] and old["sid"] == new["sid"], f"VF{n} identity changed")
        require((old["boot"] != new["boot"]) == (n in targets), f"VF{n} unexpected Windows boot")
        require((old["pid"] != new["pid"]) == (power and n in targets), f"VF{n} unexpected QEMU PID")


class Metrics:
    """Batch percentiles are retained separately. Never average quantiles."""

    def __init__(self, seed):
        self.seed = seed
        self.luid = None
        self.stats = {}

    def add(self, item):
        api = item["api"]
        require(api in APIS and item["ok"] is True, f"Probe failure {item}")
        self.luid = self.luid or item["luid"]
        require(re.fullmatch("[0-9a-fA-F]{16}", self.luid), "Invalid LUID")
        require(item["luid"] == self.luid and item["seed"] == self.seed, "Adapter or seed mismatch")
        start, end, count = item["start_ms"], item["end_ms"], item["rounds"]
        require(end >= start and count > 0, "Invalid batch")
        for key in ("elapsed_ms", "mean_ms", "p95_ms", "p99_ms"):
            require(math.isfinite(item[key]) and item[key] >= 0, f"Invalid {key}")
        row = self.stats.setdefault(
            api,
            {
                "start_ms": start,
                "end_ms": start,
                "rounds": 0,
                "elapsed_ms": 0,
                "batches": 0,
                "max_interval_ms": 0,
            },
        )
        require(
            "p95_ms" not in row and start >= row["end_ms"], f"{api} invalid batch order or clock changed"
        )
        row["max_interval_ms"] = max(row["max_interval_ms"], end - row["end_ms"])
        row["rounds"] += count
        row["elapsed_ms"] += item["elapsed_ms"]
        row["batches"] += 1
        row["end_ms"] = end
        if "total_p95_ms" in item:
            for name in ("mean_ms", "p95_ms", "p99_ms"):
                value = item["total_" + name]
                require(math.isfinite(value) and value >= 0, f"Invalid total {name}")
                row[name] = value

    def finish(self, minimum):
        for api in APIS:
            row = self.stats.get(api)
            require(row and row["rounds"] >= minimum and row["elapsed_ms"] > 0, f"Incomplete {api}")
            require("p99_ms" in row, f"Missing final batch for {api}")
            row["rounds_s"] = 1000 * row["rounds"] / row["elapsed_ms"]
        return self.stats


def overlap(rows, hosts):
    # Bound clock offsets by the guest timestamp taken inside each SSH call.
    if len(rows) == 1:
        apis = next(iter(rows.values())).values()
        return min(r["end_ms"] for r in apis) - max(r["start_ms"] for r in apis)
    first = max(r["start_ms"] + hosts[n]["offset_max"] for n in rows for r in rows[n].values())
    last = min(r["end_ms"] + hosts[n]["offset_min"] for n in rows for r in rows[n].values())
    return last - first


@asynccontextmanager
async def process(*cmd):
    proc = await asyncio.create_subprocess_exec(*cmd, stdin=PIPE, stdout=PIPE, stderr=PIPE)
    try:
        yield proc
    finally:
        if proc.returncode is None:
            proc.kill()
            await proc.communicate()


async def parallel(ids, fn):
    async with asyncio.TaskGroup() as group:
        tasks = {n: group.create_task(fn(n)) for n in ids}
    return {n: job.result() for n, job in tasks.items()}


class Run:
    def __init__(self, args, events):
        self.args = args
        self.events = events
        self.boot = None
        self.previous_cpu = None
        self.fault = False
        self.summary = {"checks": 0, "passed": 0, "stages": []}
        common = ["ssh", "-T", "-oBatchMode=yes", "-oConnectTimeout=20", "-oStrictHostKeyChecking=yes"]
        self.jump = common + [f"-oUserKnownHostsFile={args.host_keys}"]
        proxy = self.jump + ["-W", "%h:%p", args.host]
        cmd = subprocess.list2cmdline(proxy) if os.name == "nt" else shlex.join(proxy)
        self.client = common + [f"-oUserKnownHostsFile={args.guest_keys}", f"-oProxyCommand={cmd}"]

    def emit(self, event, **data):
        record = dict(time_ms=ms(), event=event, **data)
        print(json.dumps(record, separators=(",", ":")), file=self.events)
        if event in ("stage", "error", "fault", "cycle", "summary"):
            print(event, data, flush=True)

    def guest(self, n):
        return self.client + ["-p", str(31022 + n), "Administrator@127.0.0.1"]

    async def command(self, cmd, script="", timeout=60):
        async with process(*cmd) as proc:
            out, err = await asyncio.wait_for(proc.communicate(script.encode()), timeout)
            text = out.decode(errors="replace").strip()
            require(
                proc.returncode == 0,
                f"SSH exit {proc.returncode} {err.decode(errors='replace')[-500:]} {text[-500:]}",
            )
            return text

    async def host(self, script, timeout=60):
        msg = await self.command(self.jump + [self.args.host, "bash -se"], HOST + script, timeout)
        boot, *lines = msg.splitlines()
        require(not self.boot or self.boot == boot, "Host rebooted during test")
        self.boot = boot
        return lines

    async def rdp(self, n):
        # X.224 Connection Request with TLS and CredSSP. This is not a login.
        async with (
            asyncio.timeout(25),
            process(*self.jump, "-W", f"127.0.0.1:{31389 + n}", self.args.host) as p,
        ):
            p.stdin.write(bytes.fromhex("030000130ee000000000000100080003000000"))
            reply = await p.stdout.readexactly(19)
            require(reply[5] == 0xD0 and reply[11] == 2, f"VF{n} RDP negotiation {reply.hex()}")
            return int.from_bytes(reply[15:19], "little")

    async def windows(self, n):
        begin = ms()
        row = json.loads(await self.command(self.guest(n) + [ps(WINDOWS)], timeout=75))
        row.update(offset_min=begin - row["clock"], offset_max=ms() - row["clock"])
        self.emit("windows", vf=n, **row)
        row["rdp_protocol"] = await self.rdp(n)
        return row

    async def snapshot(self, ids):
        qemu = inventory(await self.host(INVENTORY))
        self.emit("host", boot=self.boot, qemu=qemu)

        async def check(n):
            row = qemu[n]
            try:
                require(
                    row["pid"] and row["qmp"]["running"] and row["kvm"]["enabled"],
                    f"VM is not running with KVM: {row}",
                )
                row.update(await self.windows(n))
                require(valid_driver(row, n), f"Intel VF not ready, Code {row['code']}")
                row["ok"] = True
            except (OSError, RuntimeError, ValueError, asyncio.IncompleteReadError) as e:
                row.update(ok=False, error=repr(e))
            self.emit("status", vf=n, **row)
            print(
                f"VF{n} {row.get('name', '-')} PID {row['pid']} {row.get('driver', '-')} {row.get('error', 'OK')}",
                flush=True,
            )
            return row

        data = await parallel(ids, check)
        require(all(row["ok"] for row in data.values()), "Guest preconditions failed")
        for field in ("sid", "key"):
            require(len({r[field] for r in data.values()}) == len(data), f"Shared Windows {field}")
        return data

    async def monitor(self, since):
        cmd = f"journalctl -kb -f --no-tail --since=@{since} -o short-precise"
        async with process(*self.jump, self.args.host, cmd) as proc:
            async for line in proc.stdout:
                text = line.decode(errors="replace").rstrip()
                if re.search("dmar|iommu|vfio|i915|guc|gpu", text, re.IGNORECASE):
                    self.emit("kernel", message=text)
                if FAULT.search(text):
                    self.emit("fault", message=text)
                    self.fault = True
                    raise RuntimeError("Host hardware fault")
            raise RuntimeError("Host kernel watch lost")

    def sample(self, lines):
        *mem, free_bytes = lines[0].split()
        data = {"free_bytes": int(free_bytes), "memory_kib": {}}
        for field in mem:
            k, v = field.split(":")
            data["memory_kib"][k] = int(v)
        cpu = list(map(int, lines[1].split()[1:9]))
        if self.previous_cpu:
            ticks = [a - b for a, b in zip(cpu, self.previous_cpu)]
            if sum(ticks):
                data["cpu_pct"] = 100 * (1 - (ticks[3] + ticks[4]) / sum(ticks))
        self.previous_cpu = cpu
        pos = lines.index("telemetry")
        data["bytes"] = {path: int(size) for size, path in (s.split() for s in lines[2:pos])}
        self.emit("resources", boot=self.boot, lines=lines[pos + 1 :], **data)
        if data["memory_kib"]["MemAvailable"] < 1024**2 or data["free_bytes"] < 2 * 1024**3:
            raise RuntimeError("Less than 1 GiB of RAM or 2 GiB of disk space available")

    async def resources(self):
        while True:
            await asyncio.sleep(10)
            self.sample(await self.host(SAMPLE))

    async def engines(self, n):
        await asyncio.sleep(3 + n / 2)
        while True:
            text = await self.command(self.guest(n) + [ps(ENGINES)])
            self.emit("engines", vf=n, active=json.loads(text or "[]"))
            await asyncio.sleep(30)

    async def probe(self, n, metric, seconds, stop):
        cmd = (
            f".\\probe.exe {PCI} {self.args.rounds} --json --seed {metric.seed} "
            f"--seconds {seconds} --batch 500 --stop-file {stop}"
        )
        self.summary["checks"] += 1
        progress = dict.fromkeys(APIS, time.monotonic())
        try:
            async with asyncio.timeout(seconds + 120), process(*self.guest(n), cmd) as p:
                while line := await asyncio.wait_for(p.stdout.readline(), 90):
                    item = json.loads(line)
                    self.emit("probe", vf=n, result=item)
                    metric.add(item)
                    now = time.monotonic()
                    progress[item["api"]] = now
                    for api, last in progress.items():
                        if "p95_ms" not in metric.stats.get(api, {}):
                            require(now - last <= 90, f"VF{n} {api} stalled")
                code = await p.wait()
                require(code == 0, (await p.stderr.read()).decode(errors="replace")[-500:])
            stats = metric.finish(self.args.rounds)
            cmd = f".\\wgpu-probe.exe {PCI} {self.args.rounds} {metric.seed} {metric.luid}"
            wgpu = json.loads(await self.command(self.guest(n) + [cmd]))
            self.emit("wgpu", vf=n, result=wgpu)
            require(
                wgpu["status"] == "PASS"
                and wgpu["pci"] == PCI
                and wgpu["seed"] == metric.seed
                and wgpu["luid"].lower() == metric.luid.lower()
                and wgpu["rounds"] == self.args.rounds,
                "wgpu device or result mismatch",
            )
            self.summary["passed"] += 1
            return stats
        except BaseException as e:
            self.emit("probe_end", vf=n, reason=repr(e))
            raise

    async def signal(self, ids, stop):
        # Each run has its own marker. On timeout leave it in place until the
        # next batch ends, even if a lost SSH channel orphaned the process.
        script = f"""
$ErrorActionPreference='Stop'
New-Item -ItemType File -Path {stop} -Force | Out-Null
for ($i=0; $i -lt 30; $i++) {{
  if (!(Get-CimInstance Win32_Process -Filter "Name='probe.exe'" |
         Where-Object CommandLine -like '*{stop}*')) {{
    Remove-Item -LiteralPath {stop}
    exit 0
  }}
  Start-Sleep -Milliseconds 500
}}
throw 'Probe did not exit at the batch boundary'
"""

        async def touch(n):
            try:
                await self.command(self.guest(n) + [ps(script)], timeout=40)
                return True
            except (OSError, RuntimeError) as e:
                self.emit("stop_error", vf=n, reason=str(e))
                return False

        results = await parallel(ids, touch)
        return all(results.values())

    @staticmethod
    def progress(metrics):
        return {n: {api: m.stats[api]["batches"] for api in APIS} for n, m in metrics.items()}

    async def load(self, hosts, operation=None):
        peers = operation is not None
        seed = int.from_bytes(os.urandom(3), "big") * 8
        metrics = {n: Metrics(seed + n + 1) for n in hosts}
        stop = f"stop-{uuid4().hex}.flag"
        seconds = max(1, self.args.seconds)
        if len(hosts) > 1 and not peers:
            # Budget for the slowest SSH clock sample and concurrent startup.
            uncertainty = max(r["offset_max"] - r["offset_min"] for r in hosts.values())
            seconds += 15 + math.ceil(uncertainty / 1000)
        if peers:
            seconds = self.args.timeout * 3 + 240
        self.emit("stage", guests=list(hosts), seconds=seconds, stop=stop, peers=peers)
        try:
            async with asyncio.TaskGroup() as group:
                jobs = {
                    n: group.create_task(self.probe(n, m, seconds, stop)) for n, m in metrics.items()
                }
                engines = [group.create_task(self.engines(n)) for n in hosts] if seconds > 5 else []
                if peers:
                    async with asyncio.timeout(90):
                        while any(len(m.stats) != len(APIS) for m in metrics.values()):
                            await asyncio.sleep(0.25)
                    await operation(metrics)
                    # Require another complete batch even after the target passes all APIs.
                    before = [api for m in metrics.values() for api in m.stats.values()]
                    counts = [row["batches"] for row in before]
                    async with asyncio.timeout(90):
                        while any(row["batches"] <= limit for row, limit in zip(before, counts)):
                            await asyncio.sleep(0.25)
                    require(await self.signal(hosts, stop), "Peer acknowledgement failed")
                    self.emit("peer_end", after=self.progress(metrics))
                rows = {n: await job for n, job in jobs.items()}
                for task in engines:
                    task.cancel()
        except BaseException:
            if not self.fault:
                await self.signal(hosts, stop)
            raise
        duration = overlap(rows, hosts)
        totals = {a: sum(row[a]["rounds_s"] for row in rows.values()) for a in APIS}
        stage = {"guests": rows, "overlap_ms": duration, "total_rounds_s": totals, "peers": peers}
        if self.args.baseline:
            summary = json.loads(Path(self.args.baseline).read_text())
            require(summary["ok"], "Failed baseline")
            base = summary["stages"][0]
            require(len(base["guests"]) == 1, "Expected single VF baseline")
            stage["speedup"] = {a: totals[a] / base["total_rounds_s"][a] for a in APIS}
        self.summary["stages"].append(stage)
        self.emit("performance", **stage)
        if len(rows) > 1:
            require(
                duration > 0 and duration >= self.args.seconds * 1000,
                f"Insufficient overlap {duration} ms",
            )

    async def recovered(self, n, old):
        async with asyncio.timeout(self.args.timeout):
            while True:
                await asyncio.sleep(5)
                try:
                    row = await self.windows(n)
                except (RuntimeError, TimeoutError, asyncio.IncompleteReadError, ValueError) as e:
                    self.emit("waiting", vf=n, reason=str(e))
                    continue
                if old["boot"] != row["boot"]:
                    # Servicing can start SSH briefly between two Windows boots.
                    if old["pending"] and (row["pending"] or row["uptime"] < 110):
                        continue
                    require(valid_driver(row, n), f"VF{n} Windows driver failure {row['code']}")
                    return

    async def shutdown(self, n, reboot=False):
        flag = "/r" if reboot else "/s"
        try:
            await self.command(self.guest(n) + [f"shutdown.exe {flag} /t 0"], timeout=15)
        except (RuntimeError, TimeoutError):
            if not self.fault:
                raise
            return await self.host(f"vm qmp win-vf{n} system_powerdown\n")

    async def power_on(self, order, old):
        # Do not restart QEMU until every targeted Windows shutdown and lease cleanup is complete.
        for n in order:
            pid = int(old[n]["pid"])
            script = f"""
vm=win-vf{n}
group=$(basename "$(readlink -e "$pf/virtfn{n}/iommu_group")")
for ((i=0; i<{self.args.timeout}; i++)); do
    if [ ! -e /proc/{pid} ] && [ ! -e /run/qemu-pci/$vm.groups ] &&
       [ ! -e /run/qemu-pci/$vm.json ] && [ "$(stat -c %a:%u:%g /dev/vfio/$group)" = 600:0:0 ] &&
       [ "$(systemctl show -p ActiveState --value qemu-vm-$vm)" = inactive ]; then
        echo "$vm group $group released"
        exit 0
    fi
    sleep 1
done
exit 1
"""
            self.emit("release", vf=n, lines=await self.host(script, self.args.timeout + 15))
        for n in order:
            self.emit("start", vf=n, lines=await self.host(f"vm start win-vf{n}\n", 100))

    async def cycle(self, targets, cycle):
        before = await self.snapshot(FLEET)
        peers = {n: row for n, row in before.items() if n not in targets}
        power = self.args.mode != "reboot"
        self.emit("cycle", mode=self.args.mode, targets=targets, number=cycle)

        async def operation(metrics=None):
            self.emit("shutdown", targets=targets, boot=self.boot)
            if metrics:
                initial = self.progress(metrics)
            await parallel(targets, lambda n: self.shutdown(n, not power))
            if power:
                await self.power_on(targets, before)
            await parallel(targets, lambda n: self.recovered(n, before[n]))
            if metrics:
                final = self.progress(metrics)
                self.emit("during_restart", targets=targets, before=initial, after=final)
                for n in peers:
                    for api in APIS:
                        require(
                            final[n][api] >= initial[n][api] + 2, f"VF{n} {api} peer progress unproven"
                        )
            after = await self.snapshot(FLEET)
            compare(before, after, targets, power)
            await self.load({n: after[n] for n in targets})

        if peers:
            await self.load(peers, operation)
        else:
            await operation()
        compare(before, await self.snapshot(FLEET), targets, power)
        self.emit("cycle_pass", mode=self.args.mode, number=cycle, targets=targets)
        self.summary["cycles_passed"] += 1

    async def exercise(self, ids):
        if self.args.action != "restart-test":
            before = await self.snapshot(ids)
            await self.load(before)
            compare(before, await self.snapshot(ids), [], False)
            return
        self.summary["cycles_passed"] = 0
        if self.args.mode == "batch":
            for i in range(self.args.cycles):
                order = list(reversed(FLEET)) if i % 2 == 0 else list(FLEET)
                await self.cycle(order, i + 1)
        else:
            for n in FLEET if self.args.vf is None else [self.args.vf]:
                for i in range(self.args.cycles):
                    await self.cycle([n], i + 1)

    async def execute(self):
        if self.args.action == "status":
            await self.snapshot(FLEET)
            return
        ids = [self.args.vf] if self.args.action == "probe" else range(self.args.count)
        since, *sample = await self.host("date +%s\n" + SAMPLE)
        self.sample(sample)
        try:
            async with asyncio.TaskGroup() as tasks:
                monitor = tasks.create_task(self.monitor(int(since)))
                resources = tasks.create_task(self.resources())
                await self.exercise(ids)
                self.sample(await self.host(SAMPLE))
                monitor.cancel()
                resources.cancel()
        finally:
            if self.fault:
                results = await asyncio.gather(*(self.shutdown(n) for n in ids), return_exceptions=True)
                self.emit("fault_shutdown", results=dict(zip(ids, map(str, results))))


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    parser.set_defaults(seconds=0, count=7, baseline=None)
    for action in ("status", "probe", "concurrent", "restart-test"):
        sub = actions.add_parser(action)
        sub.add_argument("--host", default="root@192.168.1.2")
        sub.add_argument("--host-keys", default="dist/me4p_hosts")
        sub.add_argument("--guest-keys", default="dist/vf_known")
        sub.add_argument("--output", type=Path, default=Path("dist/me4p"))
        if action == "status":
            continue
        sub.add_argument("--rounds", type=int, default=500)
        if action == "concurrent":
            sub.add_argument("--count", type=int, choices=(1, 2, 4, 7), default=7)
            sub.add_argument("--baseline", help="Single VF summary.json")
        else:
            sub.add_argument("--vf", type=int, choices=FLEET, required=action == "probe")
        if action == "restart-test":
            sub.add_argument("--mode", choices=("reboot", "power", "batch"), required=True)
            sub.add_argument("--cycles", type=int, default=1)
            sub.add_argument("--timeout", type=int, default=180, help="Windows boot or shutdown timeout")
        else:
            sub.add_argument("--seconds", type=int, default=0)
    args = parser.parse_args()
    if not re.fullmatch(r"root@[a-zA-Z0-9.-]+", args.host):
        parser.error("Expected root@host")
    if args.seconds < 0 or getattr(args, "rounds", 1) < 1:
        parser.error("Rounds must be positive and seconds nonnegative")
    if args.action == "restart-test":
        if args.mode == "batch" and args.vf is not None:
            parser.error("Batch runs the full fleet")
        if args.cycles < 1 or args.timeout < 1:
            parser.error("Positive cycles and timeout required")
    return args


def errors(exc):
    if isinstance(exc, BaseExceptionGroup):
        return [msg for e in exc.exceptions for msg in errors(e)]
    return [repr(exc)]


def main():
    args = arguments()
    path = args.output / f"{args.action}-{ms()}"
    path.mkdir(parents=True)
    print(path, flush=True)
    events = (path / "events.jsonl").open("w", encoding="utf-8", buffering=1)
    run = Run(args, events)
    run.summary.update(action=args.action, start_ms=ms(), ok=False)
    try:
        asyncio.run(run.execute())
        run.summary["ok"] = True
    except (OSError, RuntimeError, ValueError, ExceptionGroup, KeyboardInterrupt) as exc:
        run.summary["errors"] = errors(exc)
        run.emit("error", errors=errors(exc))
    finally:
        s = run.summary
        fraction = s["passed"] / s["checks"] if s["checks"] else None
        s.update(end_ms=ms(), host_boot=run.boot, probe_success_rate=fraction)
        (path / "summary.json").write_text(json.dumps(s, indent=2), encoding="utf-8")
        run.emit("summary", **{k: v for k, v in s.items() if k != "stages"})
        events.close()
    return int(not run.summary["ok"])


if __name__ == "__main__":
    sys.exit(main())
