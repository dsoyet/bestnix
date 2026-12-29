# me4p 宿主机

## 实机清单

AZW ME Pro，BIOS M4UA001。物理 Windows 保留 CS34。i5-13500H，12 核 16 线程，64 GB 内存。Live ISO 内核 6.18.71。

| 设备 | 探测结果 |
| --- | --- |
| NVMe | Samsung SSD 990 PRO 2TB × 2、980 PRO 2TB × 2 |
| SATA | ASMedia 1b21:1062 × 2，ahci |
| 管理口 | Realtek RTL8127，r8169，enp2s0，78:55:36:0d:a3:a9 |
| 其他网络 | I226-V，igc，enp48s0，78:55:36:0d:a3:a8。MediaTek 14c3:7920，mt7921e，wlp49s0 |
| GPU | Iris Xe 8086:a7a0，子系统 8086:2212，PF 0000:00:02.0，组 0 |

仅管理口使用 networkd IPv4 DHCP，ClientIdentifier 为 mac。实测地址 192.168.1.2/24，网关 192.168.1.1。使用 [operator.pub](../hosts/operator.pub) 登录 root。

## 首装与保护

仅适用于本机 990 PRO 的两个分区。以下为首次安装记录，系统更新跳过格式化与注册步骤。

| 挂载点 | PARTUUID | 用途 |
| --- | --- | --- |
| / | `2cb58669-db1b-4c31-8c1d-173848f1c59b` | p5，482918400000 字节，ext4 |
| /boot | `443330e9-6e01-4ad3-9b8e-8d8975315349` | p1，32 GiB，现有 FAT32，umask=0077 |

1. 在 Live ISO 执行 `task me4p`。按序列号用 `sgdisk --backup` 备份四块 NVMe 的 GPT。只读备份整个 ESP 和 154 个原文件的 SHA-256，保存 `efibootmgr -v`，异机复核备份。若 NixOS 启动项、当前或上一版 UKI、专用种子文件已存在则停止。
2. 核实磁盘、容量、PARTUUID、挂载状态和原文件系统。只读挂载 Btrfs，使用 `ro,rescue=nologreplay,subvolid=5` 检查隐藏文件及子卷。仅首次确认授权空分区并卸载后执行 `mkfs.ext4 -L nixos -i 8192 /dev/disk/by-partuuid/2cb58669-db1b-4c31-8c1d-173848f1c59b`。
3. 按上表挂到 /mnt 和 /mnt/boot，部署仓库至 /mnt/etc/nixos。在仓库中执行 `nixos-install --root /mnt --flake .#me4p --no-bootloader --no-root-passwd --no-channel-copy`。
4. 对照 system profile 与原生 `system.build.uki` 中的 init。将 nixos.efi 放入 ESP 的 EFI/Linux，获准修改默认系统后用 `efibootmgr --create` 为同盘 p1 注册 NixOS，路径为 `\EFI\Linux\nixos.efi`。新装时在 EFI/Linux 下用 `dd if=/dev/urandom of=me4p.rnd bs=32 count=1 conv=excl` 初始化专用种子，更新时保留。复核原文件和 GPT，确认激活的 NixOS 位于 BootOrder 首位，其他项相对顺序不变。

## 更新与恢复

在 me4p 上执行 `nixos-rebuild boot --flake /etc/nixos#me4p`。首次安装使用原生 UKI。后续 [安装钩子](../hosts/uki.nix) 用目标系统的 kernel、initrd、stub、内核参数和 init 构建未签名 UKI。同一闭包重复执行跳过写入。换代时保留 `/boot/EFI/Linux/nixos-previous.efi` 和 `/nix/var/nix/gcroots/me4p-previous`。

每次重启前停止客体，核对 `efibootmgr -v`，确认 NixOS 为默认第一项且无 BootNext 覆盖。若启动或 SSH 失败，停止重试。用固件从文件启动上一版 UKI，或从 Ventoy 进入安装介质检查系统 profile、ESP 与 SSH。确认恢复代后切回该配置。保留原 Windows 和 SUSELinux 启动路径。

## 2026-12-29 实机验收

- 首次通过 Boot0001 直启未签名 UKI，systemd-stub 262.2。根分区标签 nixos、UUID `aa84a320-2f81-4436-8750-44d354359f8e`，117899264 个 4 KiB 块，59007200 个 inode。重启后系统盘编号从 nvme0n1 变为 nvme1n1，PARTUUID 定位正确。四盘 GPT 和 UEFI 原始记录随 ESP 备份保存在 `/root/me4p-backup/`，不得提交备份。
- Linux 6.18.70，CPU 微码 0x6136，16 线程、62 GiB 可用总内存。公钥 SSH 登录成功。vm-doctor 报告 vmx、/dev/kvm、dmar0 和 dmar1，33 个 IOMMU 组，无分配冲突。日志确认 x2APIC IRQ remapping 和 translated domain。
- i915 实际加载版本 `2026.11.26-sriov`，srcversion `3C591FC06B72A39C8C0452C`，来自 updates，依赖 intel_sriov_compat。PF 模式，GuC 70.49.5 submission/SLPC/RC 开启，HuC 7.9.3 认证通过，DMC 2.20。内核有 autofs4 签名及 enable_guc taint 提示。
- `sriov_drivers_autoprobe=0`，7/7 个 VF。每个 VF 的 BAR0 为 16 MiB、BAR2 为 512 MiB。debugfs 的 gt0/iov 显示每个 VF 获得 8192 个 contexts、36 个 doorbells、585528 KiB GGTT。按 virtfnN 和 physfn 解析，每组只有对应 VF。组号与 BDF 为本次记录，配置只用 vfIndex。

| vfIndex | BDF | IOMMU 组 | 测试期间 | 退出并清理后 |
| --- | --- | --- | --- | --- |
| 0 | 0000:00:02.1 | 26 | vfio-pci | 未绑定 |
| 1 | 0000:00:02.2 | 27 | vfio-pci | 未绑定 |
| 2 | 0000:00:02.3 | 28 | 未绑定 | 未绑定 |
| 3 | 0000:00:02.4 | 29 | 未绑定 | 未绑定 |
| 4 | 0000:00:02.5 | 30 | 未绑定 | 未绑定 |
| 5 | 0000:00:02.6 | 31 | 未绑定 | 未绑定 |
| 6 | 0000:00:02.7 | 32 | 未绑定 | 未绑定 |

### VFIO 和生命周期

第 1 代上用独立临时配置执行 `switch-to-configuration test`。通过现有 qemuVMs 声明 vfzero、vfone，分别使用 vfIndex 0 和 1、1 GiB 内存和独立空白 1 GiB QCOW2。两者均手动 `vm init`、`vm start`。QEMU 11.1.2，两个 systemd 单元同时 active，独立的 `/run/qemu-vms/<name>/qmp.sock` 可用。两次 query-kvm 均返回 enabled 和 present 为 true，query-status 为 running，query-pci 均报告 VGA 8086:a7a0。vm-doctor 和 QEMU 参数确认不同的 host BDF。停止 vfzero 后 vfone 仍为 running。

两个空白实例未响应 ACPI 关机，4 秒后均由 systemd 发送 SIGTERM，Result=success。设备节点恢复 root:root 0600，日志仅见单 VF FLR，未见 PF 重置或 DMAR fault。恢复正式配置，停机后清理两项临时绑定、override 和磁盘，PF 仍为 i915。当时 vm list 为空，无自动启动。内核缺少 VFIO dma-buf，QEMU 使用 mmap 回退，P2P DMA 不可用。

### UKI 更新与复核

第 1 代启动后发现 `loader/random-seed` 被刷新。日志确认 bootctl 写入，另有 [systemd-stub](https://github.com/systemd/systemd/blob/v262/src/boot/stub.c) 在进入 Linux 前访问[同一文件](https://github.com/systemd/systemd/blob/v262/src/boot/random-seed.c)。从备份恢复该文件。第 2 代仅在 me4p 禁用共享 ESP 上的 systemd-boot-random-seed 服务，保留系统自己的随机种子服务。构建时等长替换 Stub 中唯一的 UTF-16LE 种子路径，独立使用 `EFI/Linux/me4p.rnd`。布局不匹配时构建失败。回退第 1 代会再次刷新共享文件，恢复前须考虑这一限制。

| 代 | 系统闭包前缀 | UKI SHA-256 |
| --- | --- | --- |
| 1，初装 | mwldcz2y29i1zz71k5024imz3rns16hm | c95e1210e00deed5c4b0617cdeb0985cf3eea452d4cf4af4df114dce506181a4 |
| 2，独立恢复点 | aw4qv3zaymcy4zr88v0rxcvk4dy883m8 | 325068ca80965af1afd6f060f9f995c9fcfbfd8ec403426652f388e9c718f297 |

更新后旧镜像与第 1 代哈希一致，GC root 指向对应闭包。第 2 代镜像与原生 UKI 逐字节相同。重复部署未改动两份文件的 inode 和修改时间。再次通过 BootNext 0001 启动，init、运行系统和第 2 代一致，7 个 VF 均未绑定，systemd 无失败单元。第 1 代关机末尾出现 watchdog0 未停止提示，第 2 代正常启动。四块 NVMe 的 GPT 备份逐字节一致，154 个原文件校验全部通过。原启动项含 Windows Boot Manager 和 SUSELinux，BootOrder 保持 `0002,0000,0006,0005,0004`，SecureBoot=0、SetupMode=1。

## 第 3 代与 Windows 客体

第 3 代闭包前缀 `rrdc8lrp17rk4b2lhl87m7yry70mh0j1`，UKI SHA-256 为 `0fe91ff9d4e94545beef4957affc926a1b4e7ab22519d5ef3721686999840118`。更新用 `nixos-rebuild boot --flake /etc/nixos#me4p`。当时先核实 Boot0001 指向 NixOS 的 `\EFI\Linux\nixos.efi`，在所有客体正常停止后使用 `efibootmgr --bootnext 0001`。默认 BootOrder 保持不变。

第 2 代另存为 `/root/me4p-gen2/nixos.efi`，永久 GC root 为 `/nix/var/nix/gcroots/me4p-gen2`。可用固件菜单选择仍匹配哈希的 previous 镜像。若 previous 已轮换，从 Ventoy 按上述 PARTUUID 挂载根和 ESP，核实独立备份的 SHA-256 和闭包，将备份复制到未占用的独立 EFI 文件名，使用固件的 Boot from File。恢复到第 2 代后没有常驻 VM 声明，先排查原因，再用已核实的配置重建。不要覆盖其他系统的文件或删除任一基础盘、覆盖盘或 TPM 状态。

[部署步骤](install.md)使用 [rar8x](rar8x.md) 的 `/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2`，英文 Windows 11 IoT Enterprise 26H2，基础版本 26300.9457。源文件 16102260736 字节，root:0444。通过两台主机间的 SSH 直接传至临时文件，校验后原子改名，目标同权限。独立 QCOW2，虚拟容量 64 GiB，`qemu-img check` 无错误。SHA-256 为 `cd861b8ba157ef5fd11a9ac9062b7cd184a2969458a350ea771aa9f5a9a12e05`。

[站点配置](../hosts/me4p-site.nix)按索引生成。每机 Q35、KVM、host CPU、4 vCPU、8192 MiB、VirtIO 块设备和网卡，`/var/lib/qemu/win-vfN/` 中的 `system.qcow2`、`OVMF_VARS.fd` 和 `tpm/` 独立。手动 `vm start win-vfN`。正式配置无模拟 VGA、无 VNC。保留 i915 PF，使用独立 PCIe Root Port、x-vga、本机 GOP、CCS 及 Intel 32.0.101.7092，见[对照试验和哈希](gpu-compat.md)。

| 客体 | Windows 名称 | VF | SSH | RDP |
| --- | --- | --- | --- | --- |
| win-vf0 | ME4P-VF0 | 0 | 31022 | 31389 |
| win-vf1 | ME4P-VF1 | 1 | 31023 | 31390 |
| win-vf2 | ME4P-VF2 | 2 | 31024 | 31391 |
| win-vf3 | ME4P-VF3 | 3 | 31025 | 31392 |
| win-vf4 | ME4P-VF4 | 4 | 31026 | 31393 |
| win-vf5 | ME4P-VF5 | 5 | 31027 | 31394 |
| win-vf6 | ME4P-VF6 | 6 | 31028 | 31395 |

仅监听 me4p 回环。将下例端口替换为表中对应值。使用公钥访问，RDP 测试随机密码未留存。首次人工登录前，在交互 SSH 中执行 `net user Administrator *`，按提示设置自己的密码。隧道与 mstsc 在两个终端中运行。

```powershell
ssh -J root@192.168.1.2 -p 31022 Administrator@127.0.0.1
ssh -N -L 127.0.0.1:31389:127.0.0.1:31389 root@192.168.1.2
mstsc /v:127.0.0.1:31389
```

### 首次上线发现的问题

- 启动第五台时 QEMU 先创建 socket，VFIO 固定内存期间握手超过 5 秒。`_ready` 失败，systemd 清理了 win-vf4 的记录和权限，前四台不受影响。就绪握手改用原有 30 秒期限的剩余时间。普通 QMP 命令仍为 5 秒。后续第七台启动用时约 13 秒。
- Windows 原电源计划接通电源 900 秒后睡眠。首次四机预检发现 win-vf0 为 suspended，QMP system_wakeup 唤醒后检查驱动，关闭客体交流供电空闲睡眠与休眠，再开始四机测量。VF0 随后按无人值守超时再次睡眠，Kernel-Power 42 记录 System Idle。七机都已关闭独立的 120 秒无人值守计时器。无须复位 PF。
- 四机在线时每个 QEMU 的 VmLck 为 8322816 KiB、RSS 约 8.1 GiB，MemAvailable 约 28 GiB。增加最后三台后仍有约 4 GiB 可用，未配置交换空间。根分区约 435 GiB，七个 64 GiB 覆盖盘无法同时写满。持续检查 `df -h /`、`du -sh /var/lib/qemu/*` 和 `/proc/pressure/memory`，容量不足时先减少负载，避免因宿主机空间耗尽导致 I/O 错误。

### RDP 与编码

每台分别执行[交互会话测试](probe.md)。七台都经 SSH 隧道登录 Administrator，RDP 会话 2 内窗口可见，四项回读正确。打开硬件优先、WDDM 和 AVC 硬件编码策略。VF0 初次只拿到事件 162，启用 AVC444ModePreferred 后再测，七台均取得 RemoteDesktopServices-RdpCoreTS 事件 170，硬件编码启用且名称为 Intel Quick Sync Video H.264 Encoder MFT。

下表是对应运行中的 LUID 低位和 GPU Engine 采样峰值（%）。每台 DWM、窗口探针、TermService 与 QSV 编码进程均核对了该机同一次启动的 LUID。不同客体的 LUID 仅在各自系统内有意义。

| VF | LUID 低位 | DWM 3D | 窗口 3D | TermService 视频 | 独立编码视频 |
| --- | --- | --- | --- | --- | --- |
| 0 | 4fa5 | 4.39 | 80.50 | 10.99 | 13.1 |
| 1 | 519f | 7.85 | 71.44 | 10.65 | 12.71 |
| 2 | 52a0 | 8.53 | 77.36 | 10.88 | 14.70 |
| 3 | 528b | 8.80 | 69.86 | 10.70 | 14.33 |
| 4 | 5317 | 9.79 | 67.34 | 17.67 | 16.91 |
| 5 | 5294 | 11.28 | 71.21 | 13.75 | 17.57 |
| 6 | 5295 | 10.35 | 72.93 | 15.98 | 17.09 |

Windows 将共享视频引擎标为 `eng_1_engtype_videodecode`，没有独立的 VideoEncode 计数。为确认硬件编码，使用 CS64 的 FFmpeg（SHA-256 `3ab4a9c404504ebff6662d6a48661db952f88ee7fb7d5949a711cad7a763b2cf`）分别执行以下两步，先编码合成图形，同时用 `Get-Counter '\GPU Engine(*)\Utilization Percentage'` 按编码 PID 和 LUID 采样，再由另一进程完整解码。七台均生成 720 帧并通过解码校验。RDP 有编码器选择和服务视频活动证据，无法从该计数器单独统计编码占比或判断每一帧所用的编码器。

```powershell
.\ffmpeg.exe -nostdin -init_hw_device qsv=hw:hw,child_device_type=d3d11va -re -f lavfi -i testsrc2=size=1280x720:rate=60 -vf format=nv12 -c:v h264_qsv -frames:v 720 -b:v 5M -f h264 qsv.h264
.\ffmpeg.exe -nostdin -v error -xerror -i qsv.h264 -f null -
```

### 同一启动周期的负载

宿主机 boot ID 为 `f4b06147-3d41-45d7-b011-1166dc39ad69`。运行命令见[探针](probe.md)。系统按 1、2、4、7 台逐级增加，每次检查前后各客体签名驱动 Code 0、公钥、SID、QMP running 和 KVM enabled。单机和两机测量使用 15 秒目标，四机与七机增加 SSH 时钟采样余量。测试持续期间 GuC 70.49.5 为 RUNNING。七机 28 路原生 API 负载全重叠至少 1814.354 秒，共 6696065 次正确回读，各机另用相同适配器分别完成 500 次 wgpu。七台各自的 3D Engine 峰值采样均达 98%。

| 台数 | 本地记录 ID | 共同秒数 | 主机 CPU 采样均值 | 最低可用 MiB | 最低根盘可用 GiB |
| --- | --- | ---: | ---: | ---: | ---: |
| 1 | probe-1798521633082 | 14.967 | 12.7% | 53947 | 382 |
| 2 | concurrent-1798522443669 | 23.371 | 29.4% | 45149 | 365 |
| 4 | concurrent-1798523386431 | 27.962 | 46.6% | 28683 | 339 |
| 7 | concurrent-1798524820310 | 1814.354 | 81.9% | 4667 | 258 |

各机同时运行四种负载。总吞吐是各机有效回读轮/秒之和。耗时单位 ms，均值对各机等权，P95 与 P99 取各机相应分位数中的最大值。含提交、等待、回读与 CPU 校验，不代表游戏 FPS。单机至四机为短测，七机为长测，后台系统更新和 CPU 超分配也会影响对照。

| 台数 | API | 总轮/秒 | 相对单机 | 平均 | P95 | P99 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | D3D11 | 760.6 | 1.00 | 1.311 | 2.323 | 3.146 |
| 1 | D3D12 | 806.7 | 1.00 | 1.235 | 2.083 | 2.641 |
| 1 | Vulkan 缓冲区 | 684.6 | 1.00 | 1.456 | 2.383 | 3.501 |
| 1 | Vulkan 光栅化 | 670.0 | 1.00 | 1.488 | 2.434 | 3.483 |
| 2 | D3D11 | 798.5 | 1.05 | 2.503 | 4.626 | 8.027 |
| 2 | D3D12 | 815.3 | 1.01 | 2.447 | 4.608 | 7.075 |
| 2 | Vulkan 缓冲区 | 729.5 | 1.07 | 2.735 | 4.826 | 7.937 |
| 2 | Vulkan 光栅化 | 709.9 | 1.06 | 2.810 | 4.922 | 7.740 |
| 4 | D3D11 | 983.8 | 1.29 | 4.051 | 7.191 | 10.483 |
| 4 | D3D12 | 1038.1 | 1.29 | 3.838 | 6.866 | 9.707 |
| 4 | Vulkan 缓冲区 | 886.5 | 1.29 | 4.498 | 7.798 | 11.581 |
| 4 | Vulkan 光栅化 | 865.1 | 1.29 | 4.609 | 8.174 | 11.734 |
| 7 | D3D11 | 921.9 | 1.21 | 7.610 | 16.763 | 35.973 |
| 7 | D3D12 | 972.7 | 1.21 | 7.204 | 15.534 | 33.195 |
| 7 | Vulkan 缓冲区 | 893.4 | 1.30 | 7.843 | 16.496 | 35.581 |
| 7 | Vulkan 光栅化 | 884.8 | 1.32 | 7.919 | 16.608 | 35.914 |

七机长测时 PID 和 Windows 启动事件记录号均保持不变。各机分项吞吐如下，wgpu 单列每轮平均耗时。

| VF | PID | Windows uptime 秒 | D3D11 | D3D12 | 缓冲区 | 光栅化 | wgpu ms |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 0 | 946 | 3217–5055 | 117.6 | 125.7 | 115.2 | 114.2 | 0.96 |
| 1 | 9779 | 2400–4238 | 125.7 | 133.4 | 121.8 | 120.5 | 0.83 |
| 2 | 13235 | 1504–3345 | 138.0 | 145.1 | 133.3 | 132.0 | 0.83 |
| 3 | 13276 | 1501–3341 | 124.9 | 133.1 | 122.6 | 121.6 | 0.88 |
| 4 | 23465 | 236–2074 | 141.0 | 147.4 | 135.2 | 134.0 | 1.16 |
| 5 | 23506 | 234–2072 | 136.5 | 142.6 | 131.2 | 129.8 | 0.68 |
| 6 | 23544 | 230–2070 | 138.3 | 145.4 | 134.2 | 132.7 | 0.80 |

### 功能验收结果与边界

2026-12-29。首轮 VF0 内部重启遇到 Windows 更新的多次启动，事件日志在两次启动间短暂不可用，测试报错，未计作成功。更新后 VF0 为 26300.10251。再次正常重启，Kernel-General 12 记录号从 1585 变成 1681，uptime 从 147 秒降到 20 秒，PID 946 不变，SSH、RDP 协商和 Code 0 恢复。另六台在此期间有回读进度。按缩减后的范围停止调度，未完成工具的整轮同伴检查。记录目录 `restart-test-1798526727443`、`restart-test-1798527159805`。

最终短测 `concurrent-1798527277036` 对七台分别检查 SSH、RDP 协商、Windows 身份、Code 0、Intel 签名 32.0.101.7092、QMP、KVM、独立 VFIO 组及硬件输出，七台通过。共同区间至少 13.500 秒，原生 API 合计 91345 次回读，wgpu 每台另测 50 轮。PID 和其余六台启动记录号保持不变。VF1 至 VF6 当时为 26300.9457，VF2、4、5、6 有待重启更新。七机 TPM Ready，唯一启用的本地账户均为 Administrator。首次设置时 VF4–6 自动获得 7088，安装 7092 后已核实实际加载版本。

| 项目 | VF0 | VF1 | VF2 | VF3 | VF4 | VF5 | VF6 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Windows 启动 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| SSH 与交互 RDP | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| Intel Code 0 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| D3D11 绘制 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| D3D12 绘制 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| Vulkan 缓冲区 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| Vulkan 光栅化 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| wgpu | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| RDP 硬件渲染 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| H.264 硬件编码¹ | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| 七机并发渲染 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| 30 分钟持续并发 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 | 通过 |
| Windows 内部重启 × 3 | 部分通过 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 |
| 完整停启 × 3 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 |
| 以本机为目标时另六台无中断 | 部分通过 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 |
| 两轮批量停启 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 |
| 宿主机重启后恢复 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 | 未测试 |

¹ 编码通过指独立 QSV 硬件编码、解码校验和引擎活动。RDP 编码器事件与共享引擎的观测限制见上文。结果不证明长期可靠性或完整安全隔离。[待验证事项](../TODO.md)留至维护窗口。原始 JSONL、summary.json 与 RDP 采样留在 CS64 工作区的 dist 目录，不含密码，不提交镜像或固件。

### 交付状态

七机手动启动并在线，autoStart 全部为 false。七个 VF 按开头的实测 BDF 与组号分别绑定 vfio-pci，PF 保持 i915。内核可见单 VF FLR、split lock 提示和 mmap 回退，未发现 DMAR fault、GPU hang 或共享 PF 重置。结束时根盘可用约 257 GiB。

本次启动来自第 3 代。包含 QMP 就绪修复的第 4 代已通过 test 激活并执行 `nixos-rebuild boot`，当前系统与系统 profile 指向 `sypz9kn2nyxhqpshwayz8f73a7lrl4va` 闭包，UKI SHA-256 为 `dfee2cfddf5f14f737d28b98ebc905f0affdd46e176b7580ab5cd556edd256f6`，previous 为第 3 代。第 2 代独立恢复点和 GC root 仍在。未设置新的 BootNext，未重启宿主机验证第 4 代。已复核四块 GPT、154 个原始 ESP 文件、UEFI 原有启动项和顺序以及只读基础盘 SHA-256，均保持不变。
