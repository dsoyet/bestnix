# GPU 宿主机安装与真机验收

me4p 和 rar8x 的物理 Windows 名称分别为 CS34 和 CS65，保持不变。安装前备份 GPT、EFI 文件和启动项，保留控制台和可启动的旧系统。

## 1. 记录硬件

用 UEFI 模式启动 NixOS 安装介质。在本地核实固件是否已提供 VT-x/AMD-V、VT-d/AMD-Vi 和 Intel SR-IOV 能力。不要在探测阶段修改固件或写 sysfs。使用含 pciutils 的环境执行以下只读检查。

```sh
lscpu
ls -l /dev/kvm
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
ip -br link
ip -br addr
ip route
lspci -Dnnk
journalctl -kb | grep -Ei 'DMAR|IOMMU|i915|GuC|VFIO|amdgpu'
for group in /sys/kernel/iommu_groups/*; do
  test -d "$group/devices" || continue
  echo "$group"
  ls "$group/devices"
done
```

记录磁盘与 ESP 的 UUID、管理网口永久 MAC、链路及寻址方式。从 `lspci -Dnnk` 确认显示控制器、音频和其他关联功能的完整小写 BDF 与设备 ID。BDF 格式为 `dddd:bb:ss.f`，ID 格式为 `vvvv:dddd`。不要误用子系统 ID。对每个候选功能分别检查，下面的 `BDF` 由人工设置。

```sh
dev=/sys/bus/pci/devices/"${BDF:?set BDF from inventory}"
lspci -Dvv -s "$BDF"
readlink -f "$dev/driver"
ls "$dev/iommu_group/devices"
for attr in vendor device boot_vga sriov_totalvfs sriov_numvfs reset_method; do
  if test -r "$dev/$attr"; then echo "$attr"; cat "$dev/$attr"; fi
done
ls -l "$dev"/virtfn* "$dev"/reset 2>/dev/null
```

- 安装介质可能没有补丁版 i915。安装后重查 PF、GuC、总 VF 数和每个 VF 的独立分组。若 IOMMU 不可用、分组包含管理网卡或系统盘等宿主机必需功能，停止直通配置，保留宿主机访问。
- rar8x 保持混合显卡模式，通过有线 SSH 管理，Linux 不使用任何 GPU。确认 RTX 4060 Laptop 的音频、其他功能、启动显示选择和显示端口布线。独显有可能依赖内屏转接、OEM 电源管理或固件，不能保证复位、外接输出或驱动加载成功。不启用 ACS Override、不放宽 DMA 隔离。610M 所在总线还有 PSP 和 USB，禁止强制总线复位。

## 2. 生成站点配置并安装基础系统

### rar8x

只在 Lenovo 82WM 上使用。按 [rar8x.nix](../hosts/rar8x.nix) 核对 PARTUUID 和公钥，预先构建并验证闭包与 UKI。只有首次清空已授权的空 p5 时才使用 ext4 标签 nixos、参数 `-i 8192`。NVMe 编号可能在重启后交换，必须按 PARTUUID 定位。不要重新分区或格式化 ESP。将 ext4 根和已有 FAT32 ESP 分别挂到 `/mnt`、`/mnt/boot` 后，在安装介质的仓库根目录执行。以下命令仅用于尚无 Linux UKI 的首次安装。

```sh
set -eu
host=rar8x
export NIX_CONFIG='experimental-features = nix-command flakes'
base=.#nixosConfigurations.rar8x.config.system.build
system=$(nix build --no-update-lock-file --no-link --print-out-paths "$base.toplevel")
uki=$(nix build --no-update-lock-file --no-link --print-out-paths "$base.uki")
findmnt -M /mnt
findmnt -M /mnt/boot
nixos-install --root /mnt --flake .#rar8x --no-bootloader --no-root-passwd --no-channel-copy
test "$(readlink -f /mnt/nix/var/nix/profiles/system)" = "$system"
mkdir -p /mnt/boot/EFI/Linux
test ! -e /mnt/boot/EFI/Linux/nixos.efi
cp "$uki/nixos.efi" /mnt/boot/EFI/Linux/
sync
```

#### rar8x 持久注册与修复

修复时跳过安装和复制步骤。先保存 `efibootmgr -v`、efivarfs 中实际的 BootXXXX 和 ESP 文件校验值，核对当前 UKI、init 和闭包。检查 BootNext 是否有待执行的覆盖项。以下操作须先获准将 NixOS 设为默认。不要依赖历史编号。

- 已有唯一正确项时复用。核实 GPT 分区 GUID、分区号和 `\EFI\Linux\nixos.efi`，将实际四位编号赋给 `entry`。若未激活，执行 `efibootmgr -b "$entry" -a`。若不在首位，用 `efibootmgr --bootorder "$order"`，其中 `order` 为该编号加上原顺序中除该编号外的全部编号，以逗号分隔。
- 同名异路径、重复项或其他标签指向同一文件时停止核对。仅在确认缺失时执行下方命令。`--create` 默认插到首位，`--create-only` 会漏掉 BootOrder。

```sh
set -eu
esp=$(readlink -e /dev/disk/by-partuuid/7f79629f-ec2c-46ab-a46a-8ffddafc4f56)
test "$esp" -ef "$(findmnt -nro SOURCE -M /mnt/boot)"
test -s /mnt/boot/EFI/Linux/nixos.efi
before=$(efibootmgr -v)
if printf '%s\n' "$before" | grep -i nixos; then exit 1; fi
efibootmgr --create --disk "/dev/$(lsblk -ndo PKNAME "$esp")" --part "$(lsblk -ndo PARTN "$esp")" --label NixOS --loader '\EFI\Linux\nixos.efi'
efibootmgr -v
```

复核唯一 NixOS 项带星号且排第一，Windows Boot Manager 和其他原项顺序不变。在无 BootNext 时重启，复核 BootCurrent、BootOrder、设备路径、原 EFI 文件校验值、`/proc/cmdline` 中的 init 与 `readlink -f /run/current-system`、公钥登录及 `journalctl -b -u vfio-early-win-rtx -u vfio-early-win-amd`。仅需单次覆盖时才用 `efibootmgr --bootnext "$entry"`，它不修改持久顺序。

#### rar8x 更新与回退

更新钩子不注册启动项，也不写 BootOrder 或 BootNext。当前项始终指向当前文件。

更新时在本机仓库执行 `nixos-rebuild boot --flake .#rar8x`。[安装钩子](../hosts/uki.nix) 用 ukify 和目标代的 EFI Stub、内核、initrd、内核参数及 init 路径生成镜像，替换前将旧镜像存为 `EFI/Linux/nixos-previous.efi`，通过 GC root 保留对应闭包。首次安装没有上一版。回退时从固件选择该文件，或通过安装介质为该文件创建一次性启动项。启动后再将系统配置切回对应代。

### me4p

只在 AZW ME Pro 上使用 [me4p 安装记录](me4p.md) 中的 PARTUUID。执行 `task me4p` 后，按上述流程使用 `.#me4p` 的系统和原生 UKI。禁止套用 rar8x 的 ESP 路径。预先检查两个 UKI 文件和 NixOS 启动项均不存在，冲突时停下核对。只用 `--create-only` 新建启动项，用 BootNext 单次引导。两台主机均通过 `/etc/nixos` 更新，使用同样的 UKI 回退流程。

### me4p 的七台 Windows 客体

先阅读 [固件与驱动对照](gpu-compat.md) 和 [宿主机实测记录](me4p.md)。第 2 代恢复镜像保留在 `/root/me4p-gen2/nixos.efi`，闭包由 `/nix/var/nix/gcroots/me4p-gen2` 固定。更新前检查这对恢复文件。不要将镜像、固件、私钥或种子放入仓库。

1. 仅使用 [rar8x 的只读基础镜像](rar8x.md)。在源主机确认 root:0444，按 me4p 记录的哈希核验。使用临时授权的 SSH 在两机间直接复制至目标目录中的新临时文件，传输后校验 SHA-256、`qemu-img info` 和 `qemu-img check`。确认 QCOW2 独立、64 GiB、无错误，再设为 root:0444，在同一目录无覆盖重命名。保持基础盘只读，禁止直接启动或合并。
2. 将本机 GOP 安装到指定路径。用 `task me4p` 检查配置。应用引导配置并通过 BootNext 重启。逐一执行 `vm init win-vf0` 至 `vm init win-vf6`，只在目录中无现有磁盘时执行。每次扩容前检查 `free -m`、`df -h /` 和 `du -sh /var/lib/qemu/*`。7 × 64 GiB 超过根分区可用空间，需控制实际增长。
3. 新装时在独立临时副本对待初始化的 VM 设 `video = true;`、`vfXvga = false;`、`vncDisplay = 10 + vfIndex;`，保留 Root Port。执行 `nixos-rebuild test` 后手动启动，使用 SSH 隧道访问 5910–5916，或通过 QMP screendump 和 send-key 操作。等待首次自动重启和更新，若出现恢复页选择 Next。设置临时本地用户、随机密码及安全答案。进入桌面并验证 Administrator 公钥后注销临时会话，仅删除对应用户和配置文件。SSH 可用或 IMAGE_STATE_COMPLETE 单独出现都不足以证明已完成 OOBE。
4. 在客体内执行 `Rename-Computer ME4P-VF0`（按索引修改），确认设备 ID，解包已验证的驱动，用 `pnputil /add-driver Graphics\iigd_dch.inf /install` 安装。设置 Terminal Services 策略 `fEnableWddmDriver`、`bEnumerateHWBeforeSW`、`AVCHardwareEncodePreferred`、`AVC444ModePreferred` 为 DWORD 1，RTC 使用 UTC（RealTimeIsUniversal）。执行 `powercfg /change standby-timeout-ac 0` 和 `powercfg /change hibernate-timeout-ac 0` 避免空闲自动挂起。另执行 `powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP 7bc4a2f9-d8fc-4469-b07b-33eb785aaca0 0`、`powercfg /setactive SCHEME_CURRENT`，关闭无人值守唤醒后的独立睡眠计时器。正常关机并确认 lease 消失。恢复正式纯 VF 配置再启动，检查设备状态与实际渲染。勿在首次初始化完成前依赖 Administrator 配置文件持久化。
5. 按 [探针说明](probe.md) 和 [wgpu 说明](wgpu.md) 将两个可执行文件放入每台客体的 Administrator SSH 起始目录。确认主机密钥后使用专用 known_hosts 运行验收。自主设置 RDP 密码应通过交互式 `net user Administrator *`，测试脚本会轮换其目标账户的密码。

## 3. 配置直通和网络

在新系统中进入保留站点配置的仓库，重新设置 `host`。me4p 已分配全部 VF，使用示例必须另建测试配置并替换现有站点声明。rar8x 已声明两台 Windows 客体，使用 AMD 示例时需替换站点声明，避免重复分配。地址全部来自本机清单。不要将两套示例合并。

```nix
(import ../examples/intel.nix { pf = "<intel-pf-bdf>"; })
```

```nix
(import ../examples/amd.nix {
  gpu = { bdf = "<gpu-bdf>"; id = "<gpu-id>"; };
  audio = { bdf = "<audio-bdf>"; id = "<audio-id>"; };
})
```

- [Intel 示例](../examples/intel.nix) 为三个客体各分配一个 VF。可先只保留 win11 并将 `count` 调成 1。允许值为 1 至 7，受实际硬件限制。`vfIndex` 从 0 开始。Linux 6.18 通过[上游 NixOS 模块](https://github.com/strongtz/i915-sriov-dkms/blob/2026.11.26/docs/install-nixos-host.md)构建 i915。服务遵循[隔离 VF 的原则](https://github.com/strongtz/i915-sriov-dkms/blob/2026.11.26/docs/block-vfs.md)，在创建前关闭自动探测，按 `virtfnN` 找到实际 BDF，逐个绑定。PF 始终留给 i915。不得按设备 ID 批量绑定。旧驱动兼容性实验可设 `virtualisation.intelSriov.enableCcs = true;`，重启后确认 `i915.xelp_enable_ccs=1`。
- [AMD 示例](../examples/amd.nix) 的 GPU 和音频均设 `early = true;`，在 initrd 处理。若组内还有其他功能，逐一核实并将能安全交出的完整组分给同一 VM。普通 `early = false;` 适用于已经由 vfio-pci 绑定或无驱动的设备。服务不会强行卸载在用驱动。可按设备加入 `resetMethod` 和 `properties`，仅使用硬件 `reset_method` 列出的方式与 `qemu-system-x86_64 -device vfio-pci,help` 支持的参数。保持默认值直到确有真机证据。
- 用户网络转发只监听回环地址，默认 TCP，也可设 `protocol = "udp";`。Intel 示例的 core 使用 networkd 建立的隔离桥 `brlab`，不带物理端口、DHCP 或默认路由。用 `networkctl status brlab` 和 `ip link show master brlab` 核对 TAP。接入已有网桥时指定 `network.bridge`，移除 `network.forwards`。二层互通还需同网段地址和对端。MAC 默认稳定，跨宿主机同一二层网络应显式设置全网唯一的 `network.mac`。

在本机维护窗口运行 `nixos-rebuild boot --flake ".#$host"`，正常关闭客体。rar8x 核对默认项及有无 BootNext 覆盖，me4p 设置并核对 BootNext，再重启宿主机。内核、驱动、initrd 绑定、PF 或 VF 数量变化均应这样处理。服务不会销毁已有 VF。检查 `vm-doctor`、`journalctl -b -u intel-sriov` 或 `journalctl -b -u vfio-early-win11`。Intel oneshot 成功后可以处于 inactive，结合退出码、绑定状态和日志判断。两台主机均按上文的 UKI 回退步骤操作。

## 4. 安装客体和驱动

根据示例准备合法获得并校验过的安装镜像和 [VirtIO Windows 驱动 ISO](https://github.com/virtio-win/virtio-win-pkg-scripts/blob/master/README.md)。镜像留在宿主机文件系统，确保对应 `qemu-<name>` 可以遍历父目录并读取文件。首次排障可以暂时省略 `vfIndex` 或 `pci` 并保留 VGA，确认远程连接后再安排直通。AMD 的早期绑定需重启宿主机。

```sh
vm list
vm init win11
vm start win11
vm status win11
journalctl -b -u qemu-vm-win11
vm qmp win11 query-status
vm qmp win11 query-pci
vm args win11
```

在宿主机上以管理员执行。只对全新磁盘运行一次 `vm init`。QEMU 启动后等 QMP 就绪再查询。默认状态目录 `/var/lib/qemu/win11` 内有系统盘、`OVMF_VARS.fd` 和可选 `tpm/`。自定义 `disk.path` 要先为该用户准备可写目录，修改 `sizeGiB` 不会扩容现有盘。禁止共享可写盘。停机后一并备份系统盘、VARS 和 TPM，单独保存 BitLocker 恢复密钥。QMP 位于 `/run/qemu-vms/win11/qmp.sock`，仅向可信管理员开放。直通客体运行时才能获得已准备的 PCI 参数。查看当前进程的实际参数可用 `systemctl status qemu-vm-win11`。

从管理工作站建立 SSH 隧道，将 `$host` 换成可达的实际主机名或地址。

```sh
ssh -N -L 5901:127.0.0.1:5901 -L 13389:127.0.0.1:13389 root@"$host"
```

VNC 客户端连接本机 TCP 5901。回环 VNC 无密码，避免在有不可信本地用户的主机上启用。server 改用 5902 与 23389，core 仅有 5903。VNC 安装结束后将 `vncDisplay` 设为 `null`。

1. 在 UEFI 启动菜单中选系统安装光盘。win11 使用 TPM 2.0，需核查所选 Windows 版本的固件、Secure Boot 及硬件要求。未预设客体 Secure Boot 密钥。Server 2025 的 server 选择 Desktop Experience，core 选择 Server Core。
2. 安装程序找不到 VirtIO Block 硬盘时，选择加载驱动，浏览第二张光盘的 `viostor` 下与 OS 和 amd64 匹配的目录。网络驱动从 `NetKVM` 对应目录安装。可在设备管理器更新驱动，或在管理员终端用 `pnputil /add-driver "<directory>\*.inf" /subdirs /install`。重启后核实系统盘、网络和 TPM，再移除配置中的两张 ISO。
3. 使用支持 RDP 主机的版本，启用远程桌面、网络级别身份验证和相应防火墙规则，授权测试账号。确认能经隧道连接 `127.0.0.1:13389`。按[微软 RDS 图形策略](https://learn.microsoft.com/windows-server/virtualization/hyper-v/deploy/deploying-graphics-devices-using-dda)在计算机配置的管理模板中进入 Windows 组件 → 远程桌面服务 → 远程桌面会话主机 → 远程会话环境，启用所有会话使用硬件图形适配器。需要时另启用 [H.264/AVC 硬件编码](https://learn.microsoft.com/windows/client-management/mdm/policy-csp-admx-terminalserver#ts-server-avc-hw-encode-preferred)。执行 `gpupdate /force`，重启并重连。分别核对策略结果、应用 3D 引擎与视频编码引擎负载。
4. 在客体内安装与硬件 ID、系统版本匹配的 Intel 显卡驱动或 NVIDIA 笔记本/OEM 显卡与 HDMI 音频驱动。记录安装包版本。黑屏时先查 QMP 和 RDP，等待驱动安装完成后正常关机再启动。Server 版驱动支持需逐项确认，记录不支持和 Code 43。
5. 保留 VGA 可通过 VNC 恢复，但应用可能选错适配器。验证远程管理后可试 `video = false;` 并同时移除 VNC。需要测试 Intel GOP 时，按[上游 Windows 指南](https://github.com/strongtz/i915-sriov-dkms/blob/2026.11.26/docs/install-windows-guest.md)从有权使用的匹配固件离线提取和核验，只在 win11 中添加 `vfRom = "/var/lib/qemu/rom/intel-gop.rom";`。NVIDIA 可在 `gpu` 参数中加入 `rom = "/var/lib/qemu/rom/laptop.rom";`，须与具体板卡及子系统匹配。确认文件格式适合 QEMU、只读且客体进程可访问。没有匹配 ROM 时保持为空。无需刷写宿主机固件。
6. 实验性 [Validation OS](https://learn.microsoft.com/windows-hardware/manufacture/desktop/validation-os-overview?view=windows-10) 可复用 core 的资源设置，使用独立名称与磁盘，先停用 core 释放 VF 和端口。按[微软部署方式](https://learn.microsoft.com/windows-hardware/manufacture/desktop/validation-os-boot?view=windows-10)定制含存储、网络及 GPU 驱动的镜像，借助 WinPE 安装 ISO 将其应用到该客体自己的虚拟盘。Server Core 和 Validation OS 的图形组件、桌面与远程能力有差异，缺少 DWM 或有效输出时仅记录可验证的项目。
7. Linux 使用同一模块，将 `installISO` 指向发行版镜像。支持 VirtIO 的发行版可省略 `virtioISO`。需要 SSH 时为用户网络声明高位端口转发至 22，再经宿主机 SSH 隧道连接。

## 5. 运行、更新与恢复

- `systemctl stop qemu-vm-win11` 会先通过 QMP 请求 ACPI 关机。在客体中将电源按钮动作配置为关机。默认等待 90 秒，可调 `shutdownTimeout`。超时后 systemd 发送 SIGTERM，仍未退出时按单元停止超时发送 SIGKILL，可能丢失未刷盘数据。检查 journal，确认客体确实正常退出。`vm reset win11` 是硬复位，仅用于故障处置。
- 运行中的 VM 默认不会因单元内容变化而自动重启。内存、CPU、ISO、设备、网络、QEMU 和固件更新需激活新配置，再计划 `systemctl restart qemu-vm-win11`。先停机再移除或更名、变更网桥或重分配资源。更名不会迁移数据。首次正常关机和再次启动均通过后，再考虑 `autoStart = true;`。
- 启动失败时检查 `systemctl cat qemu-vm-win11`、`journalctl -b -u qemu-vm-win11`、`vm-doctor` 和内核日志。异常不会导致无限重启。发现 IOMMU 冲突、设备 ID 改变或仍由宿主驱动占用时回到硬件清单核实，不要删除运行时占用记录或重建 VF。回退系统代际不会回滚可写盘和 TPM。

## 6. 真机验收清单

在同一工作负载、分辨率和驱动版本下记录主机内核、配置提交、BDF、IOMMU 组、客体版本、会话类型及日志。每项分别标记通过、失败或未测及原因。离线测试不能代替以下证据。

| 项目 | 操作与通过条件 |
| --- | --- |
| 主机绑定 | 对照 `vm-doctor`、`lspci -Dnnk`、`virtfn*` 和 `vm qmp win11 query-pci`。PF 留在 i915，已分配 VF 或 NVIDIA 全组和 Radeon 均在 vfio-pci。没有 IOMMU fault。 |
| 设备与 API | 设备管理器或 `pnputil /enum-devices /class Display` 无错误。用 DXGI 枚举并记录目标硬件适配器的 LUID、厂商、设备 ID 和输出，排除 WARP。对该适配器分别运行 D3D11、D3D12 示例，创建设备、绘制并读回已知图像。 |
| Vulkan、wgpu 与 CUDA | `vulkaninfo --summary` 核对设备后运行对应 GPU 的绘图样例。用 wgpu 枚举并显式选择同一硬件后端，绘制并核验读回。NVIDIA 再运行 `nvidia-smi` 和 CUDA `deviceQuery`、`vectorAdd`，核对计算结果。 |
| DWM 与 Present | 分别测试控制台和 RDP。先确认应用确实在目标 GPU 渲染，再用 DXGI 输出枚举和 QueryDisplayConfig 检查活动目标及连接路径。运行带帧号的窗口，用 PresentMon 或 ETW 跟踪 Present、DWM 合成和实际显示帧，并在目标屏幕或客户端核对帧号。记录跨适配器复制、掉帧和无输出情况。 |
| 持久化与复位 | 多轮客体重启、完整关机再启动、宿主机冷启动。确认 VARS 启动项、TPM 身份和测试文件保留，QMP 重连成功，每轮重新渲染。检查内核复位、驱动错误和是否被强制终止。 |
| Intel 并发隔离 | 分别测单 VF 基线与多个 VF 同时渲染的帧率、P95 帧时及总吞吐。每个客体用不同图案和校验值。正常停启一台时观察其他客体持续渲染、数据正确且 PF 无重置。记录性能干扰和异常传播，此项无法证明完整安全隔离。 |

成功渲染可以发生在离屏缓冲区。活动显示目标可能属于虚拟显卡或远程会话。即使 Present 调用成功，也需独立验证实际可见输出。QEMU `screendump` 和 VNC 通常只能观察虚拟显示设备，不能据此判定直通 GPU 是否正确输出。
