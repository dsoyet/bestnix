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
4. 对照 system profile 与原生 `system.build.uki` 中的 init。将 nixos.efi 放入 ESP 的 EFI/Linux，用 `efibootmgr --create-only` 为同盘 p1 注册 NixOS，路径为 `\EFI\Linux\nixos.efi`。新装时在 EFI/Linux 下用 `dd if=/dev/urandom of=me4p.rnd bs=32 count=1 conv=excl` 初始化专用种子，更新时保留。复核原文件、GPT、启动项与 BootOrder 后设置 BootNext。

## 更新与恢复

在 me4p 上执行 `nixos-rebuild boot --flake /etc/nixos#me4p`。首次安装使用原生 UKI。后续 [安装钩子](../hosts/uki.nix) 用目标系统的 kernel、initrd、stub、内核参数和 init 构建未签名 UKI。同一闭包重复执行跳过写入。换代时保留 `/boot/EFI/Linux/nixos-previous.efi` 和 `/nix/var/nix/gcroots/me4p-previous`。

每次重启前停止客体，核对 `efibootmgr -v`，用 `efibootmgr --bootnext NNNN` 指定实际 NixOS 编号。若启动或 SSH 失败，停止重试。用固件从文件启动上一版 UKI，或从 Ventoy 进入安装介质检查系统 profile、ESP 与 SSH。确认恢复代后切回该配置。保留原 Windows 和 SUSELinux 启动路径。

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

两个空白实例未响应 ACPI 关机，4 秒后均由 systemd 发送 SIGTERM，Result=success。设备节点恢复 root:root 0600，日志仅见单 VF FLR，未见 PF 重置或 DMAR fault。恢复正式配置，停机后清理两项临时绑定、override 和磁盘，PF 仍为 i915。当前 vm list 为空，无自动启动。内核缺少 VFIO dma-buf，QEMU 使用 mmap 回退，P2P DMA 不可用。

### UKI 更新与复核

第 1 代启动后发现 `loader/random-seed` 被刷新。日志确认 bootctl 写入，另有 [systemd-stub](https://github.com/systemd/systemd/blob/v262/src/boot/stub.c) 在进入 Linux 前访问[同一文件](https://github.com/systemd/systemd/blob/v262/src/boot/random-seed.c)。从备份恢复该文件。第 2 代仅在 me4p 禁用共享 ESP 上的 systemd-boot-random-seed 服务，保留系统自己的随机种子服务。构建时等长替换 Stub 中唯一的 UTF-16LE 种子路径，独立使用 `EFI/Linux/me4p.rnd`。布局不匹配时构建失败。回退第 1 代会再次刷新共享文件，恢复前须考虑这一限制。

| 代 | 系统闭包前缀 | UKI SHA-256 |
| --- | --- | --- |
| 1，previous | mwldcz2y29i1zz71k5024imz3rns16hm | c95e1210e00deed5c4b0617cdeb0985cf3eea452d4cf4af4df114dce506181a4 |
| 2，当前 | aw4qv3zaymcy4zr88v0rxcvk4dy883m8 | 325068ca80965af1afd6f060f9f995c9fcfbfd8ec403426652f388e9c718f297 |

更新后旧镜像与第 1 代哈希一致，GC root 指向对应闭包。当前镜像与原生 UKI 逐字节相同。重复部署未改动两份文件的 inode 和修改时间。再次通过 BootNext 0001 启动，init、运行系统和第 2 代一致，7 个 VF 均未绑定，systemd 无失败单元。第 1 代关机末尾出现 watchdog0 未停止提示，第 2 代正常启动。四块 NVMe 的 GPT 备份逐字节一致，154 个原文件校验全部通过。原启动项含 Windows Boot Manager 和 SUSELinux，BootOrder 保持 `0002,0000,0006,0005,0004`，SecureBoot=0、SetupMode=1。

未安装 Windows Guest。真实渲染、驱动支持、并发隔离、Guest Reset、独立重启稳定性、RDP 图形与编码均待验证。下一阶段优先复用 `/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2` 只读基础镜像及独立覆盖盘，参见 [rar8x](rar8x.md)。
