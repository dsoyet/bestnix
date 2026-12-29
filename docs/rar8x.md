# rar8x 双 GPU 实机记录

**验收部分通过。** 第 3 代宿主机能同时运行两台硬件加速的 Windows。
610M 可驱动笔记本内屏，但在同一次宿主机启动中，退出 QEMU 后再次启动
曾多次报 Code 43。Windows 内重启也复现，预先禁用设备再启用则触发
IOMMU 页错误。**不要在同一次宿主机启动中复用 610M。** RTX 的物理输出
仍待接外屏核实。详见文末的并发与复位记录。

## 默认启动与恢复

2026-12-30 修复前 Boot0000 已指向 SanDisk，EFI 变量中没有 NixOS。
旧记录中的 NixOS 未加入 BootOrder，无法靠默认顺序启动，条目丢失原因未确定。
按[持久注册流程](install.md#rar8x-持久注册与修复)修复后，无 BootNext 重启实测
BootCurrent 为 0001，BootOrder 为 `0001,0002,2001,2002,2003`。
每次重启前用 `efibootmgr -v` 核实首项为激活的 NixOS，指向本机 ESP
的 `\EFI\Linux\nixos.efi`，且无 BootNext 覆盖。若不符，停止并核对。
历史备份中的编号不再适用于重启命令。

## 恢复 610M 加速

发现 `IO_PAGE_FAULT` 时立即停止测试，保存宿主机内核日志并正常关机。
无页错误时可在 Guest 内运行 `C:\ProgramData\probe.exe 1002:164e 5`。若无硬件适配器，
再用 `pnputil /enum-devices /class Display /connected` 核对 Code 43。
目前已经验证的恢复操作需要同时中断两台 VM。保存工作，在两台 Windows
内分别执行 `shutdown /s /t 0`，等待 `vm list` 均为 inactive。以 root 执行

```sh
set -eu
for g in win-rtx win-amd; do
  test "$(systemctl show qemu-vm-$g -p ActiveState --value)" = inactive
done
cmp /root/rar8x-m0/nixos.efi /boot/EFI/Linux/nixos-previous.efi
efibootmgr -v
```

按上节核对后执行 `systemctl reboot`。
恢复 SSH 后先核对 `vm-doctor`，再执行 `vm start win-amd` 和
`vm start win-rtx`，重新做两台的硬件回读。禁止强制复位 08 总线。
SSH 若未恢复，停止自动重试，转入下面的恢复流程。

## 恢复单卡宿主机

12 月 29 日的基线为 `5ac0166`，系统代 1。原机只有一个 UKI。
`/root/rar8x-m0/` 保存原配置、启动项、EFI 清单、UKI 和系统路径。
`/nix/var/nix/gcroots/rar8x-single` 独立保留旧闭包。双卡测试期间
不要再轮换 UKI。NixOS 项指向当前 UKI，不能用它直接启动 previous。

- SSH 不可用时停止远程重试，在固件文件选择器打开
  `\EFI\Linux\nixos-previous.efi`。若固件无文件选择器，从 UEFI Linux
  安装介质启动，按下面命令只挂载本机 ESP，校验后恢复旧 UKI。
- SSH 可用时先正常关闭所有 Guest。可直接使用已挂载的 `/boot`，
  跳过挂载步骤，将下方 `/mnt` 换为 `/boot`。

```sh
set -eu
mount /dev/disk/by-partuuid/7f79629f-ec2c-46ab-a46a-8ffddafc4f56 /mnt
cd /mnt/EFI/Linux
echo 'b6496dc05be2a53c0c8e871b11e51a2ea7bc817ab40360f21f29742295040a37  nixos-previous.efi' | sha256sum -c -
cp nixos-previous.efi .restore.tmp
sync -f .
mv -f .restore.tmp nixos.efi
sync -f .
efibootmgr -v
```

核对默认项后执行 `systemctl reboot`。
确认 `readlink -f /run/booted-system` 与 `cat /root/rar8x-m0/generation`
一致后，以 root 执行 `nix-env -p /nix/var/nix/profiles/system --switch-generation 1`，
将 `/root/rar8x-m0/nixos/.` 复制回 `/etc/nixos/`。若仅从文件选择器引导，
还须按上述方法恢复默认的 NixOS 文件。回退不改变 BootOrder。

## 基础镜像与部署

在 CS64 使用 PowerShell 7.4 以上运行 `task windows:build`，脚本自动提权。
[构建脚本](../windows/build.ps1) 从 `E:\HD\ISO` 只读挂载客户端 ISO 和
`virtio-win.iso`，按映像名和版本选索引。仅在新建的临时 VHDX 内创建 GPT、
260 MiB FAT32 ESP、16 MiB MSR 和 NTFS 系统卷。DISM 应用系统并注入
viostor 和 NetKVM，BCDBoot 显式指定虚拟 ESP，卸载后由 qemu-img 转换和检查。
本次安装源是
英文 Windows 11 IoT Enterprise 26H2，WIM 索引 2，26300.9457，
64 GiB 动态虚拟盘。基础盘仅用于派生，禁止启动、提交差分到基础盘或覆盖。
本次产物 SHA-256 为
`cd861b8ba157ef5fd11a9ac9062b7cd184a2969458a350ea771aa9f5a9a12e05`。
重建会产生新的分区标识，须使用新产物的实际哈希。

首次配置前务必按下方 610M 固件步骤准备本机 ROM。安装到 `/var/lib/qemu/images/rar8x-610m-gop.rom`，属主 root，模式 0444。配置时，在已核实的 rar8x 上运行 `task rar8x`，按[更新流程](install.md)
部署系统、核对恢复镜像和默认启动项并重启。确认 `vm list` 中两台均
处于 inactive 后，在 CS64 执行以下步骤。仅适用于全新目录，若已有同名
文件应停止并核对现有部署。

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$server = 'root@192.168.1.3'
$file = 'dist/windows-11-iot-26h2.qcow2'
$sha = (Get-FileHash $file).Hash.ToLower()
$base = '/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2'
ssh $server "install -d -m 755 /var/lib/qemu/images && test ! -e $base && test ! -e $base.part"
scp $file "${server}:$base.part"
ssh $server "set -e; echo '$sha  $base.part' | sha256sum -c -; chmod 0444 $base.part; mv -n $base.part $base"
ssh $server 'vm init win-rtx && vm init win-amd'
```

`disk.base` 声明单层只读 QCOW2，`vm init` 从其继承容量。每次启动都
核对差分盘引用的绝对路径和格式，拒绝未声明的后端或可写基础盘。
`vm start win-rtx` 和 `vm start win-amd` 各自在自己的目录生成 VARS 与 TPM。
用 `vm qmp win-rtx query-status` 检查 QEMU，使用 Windows 内的
`shutdown /s /t 0` 关机，确认服务已停止后再启动。

首次启动通过 specialize 设置随机计算机名、独立 SSH 主机密钥和随机
Administrator 密码。OpenSSH Server 来自 CS64 同版本的微软签名文件。
使用与 `hosts/operator.pub` 对应的密钥，通过跳板访问 Windows。
在交互式 SSH 会话执行 `net user Administrator *` 设置独立 RDP 密码，
通过隧道连接本地对应端口。禁止在命令行或仓库写入密码。
提示输入新密码时不要回显。隧道建立后用 mstsc 分别连接
`127.0.0.1:13389`（RTX）和 `127.0.0.1:23389`（AMD）。

```powershell
ssh -J root@192.168.1.3 -p 10022 Administrator@127.0.0.1
ssh -J root@192.168.1.3 -p 20022 Administrator@127.0.0.1
ssh -N -L 13389:127.0.0.1:13389 -L 23389:127.0.0.1:23389 root@192.168.1.3
```

参阅[端口、固件与复位约束](gpu-compat.md)和[图形探针](probe.md)。

在 AMD 客体内以管理员 PowerShell 设置下列策略，重新登录 RDP 后验证。
策略本身不能证明实际的硬件编码。

```powershell
$ts = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
if (!(Test-Path $ts)) { New-Item -Path $ts | Out-Null }
foreach ($name in 'bEnumerateHWBeforeSW','AVCHardwareEncodePreferred') {
    New-ItemProperty -Path $ts -Name $name -PropertyType DWord -Value 1 -Force | Out-Null
}
```

## 2026-12-29 实测

- M0 通过 `task rar8x`、17 项离线测试和 UKI 内嵌 init 检查。
  第 2 代实际安装的 UKI SHA-256 为
  `a6aa8624f95941421b02b4eb3a58c9f48424197b005952ecf53c2ac7f9266240`。
  previous 与原文件逐字节相同，其余 151 个 EFI 文件未变。
- M1 从 BootNext 0000 启动，SSH 可达，BootOrder 和启动项不变，
  SecureBoot=0，SetupMode=1。6.18.70 下两个 initrd 服务成功，
  组 16 的 01:00.0/1 和组 21 的 08:00.0 由 vfio-pci 管理，空闲分别为
  D3cold、D3hot。sysfb_init 已禁用，/proc/fb 空，无 DRM 设备节点、
  amdgpu、nouveau 或桌面。KVM 与 AMD-Vi 中断重映射正常，失败服务为 0。
  基线已有的 ACPI PB2 AE_NOT_FOUND 仍在。PSP、USB 保持宿主机驱动。
- 切换前 eDP 已连接，首选 2560×1600。保存本机 VFCT 和 44544 字节的
  amdgpu VBIOS 到基线目录。VFCT 偏移 104 处数据与导出 ROM 相同，校验和为 0，PCIR 指向 1002:164e，类型 0 且为最后一项，无内嵌 EFI GOP。

## 驱动来源

本地 nvamsi.inf 缺少本机子系统匹配。按完整硬件 ID 从 Microsoft Update
Catalog 取得驱动包，核对目录文件摘要与 INF。以下为本次使用的候选包。
复现最终配置选用下表的 RTX 包和下文 AMD 26.12.1。表中旧 AMD 包仅用于
对照，未验证完全跳过旧包时的扩展驱动状态。新建客体应先完成 OOBE
及其自动重启，准备好组合 ROM 和根端口，在宿主机重新引导后的第一次
AMD Guest 启动中安装显示驱动。驱动安装后若需重启，按上文恢复步骤操作。

| 设备 | 版本 | INF | CAB SHA-256 |
| --- | --- | --- | --- |
| [RTX 4060](https://www.catalog.update.microsoft.com/ScopedViewInline.aspx?updateid=ff65b09f-72cd-4bb3-8341-25f13121e2c9) | 32.0.15.6626 | nvlt.inf，28E0 / 3C5117AA | `29ac91fe42f8235026a889538160e4741e222bccd7e290050d53e1ce41d9b588` |
| [610M](https://www.catalog.update.microsoft.com/ScopedViewInline.aspx?updateid=31f0af05-902f-4eb4-8e42-a585c04c35a8) | 32.0.11016.14003 | u0413053.inf + amduw23e.inf，164E / 3C5117AA / D8 | `100c60fee56f9fff6568951fd15063ab52d451d13c14086b738922824e888995` |

用 `scp -O` 通过相应跳板端口把 CAB 和探针复制到各自的管理员目录。
本次 SFTP 子系统未能建立会话。用 `Get-FileHash` 核对后，在对应 Guest 下
运行以下命令，替换实际 CAB 名。只对匹配的 INF 执行安装。

```powershell
New-Item -Type Directory -Force gpudrv | Out-Null
expand.exe -F:* driver.cab gpudrv
Get-ChildItem gpudrv -Recurse -Filter *.inf |
  Where-Object Name -in 'nvlt.inf','nvhda.inf','amduw23e.inf','u0413053.inf' |
  ForEach-Object { pnputil.exe /add-driver $_.FullName /install }
Get-CimInstance Win32_VideoController |
  Format-Table Name,DriverVersion,ConfigManagerErrorCode,CurrentHorizontalResolution
```

## Guest 实测

完整系统镜像由分阶段脚本生成，仓库合并版通过解析和已有产物保护检查，
未再生成第二份。安装源不含 OpenSSH Server 组件包，使用同版本系统文件，
后续随基础镜像重建时须重新验证版本和签名。首次启动应等待 specialize
完成及系统自动重启，检查 `C:\Windows\Setup\Scripts\specialize.log`。
控制台 OOBE 仍可能提示创建本地账户，SSH 和 RDP 可独立使用。
QEMU 两台都报告 VFIO dma-buf 不可用，回退到 mmap，不能使用 P2P DMA。

- `win-rtx` 为 WIN-99JI19DJVUO。通用显卡驱动报 Code 10。匹配的
  NVIDIA 566.26 和音频驱动安装成功。重启后设备码 0，LUID 5a45。
  SSH 会话 3 轮、RDP 交互任务 12 轮均通过 D3D11、D3D12、Vulkan
  和 CUDA 回读。RDP 会话 2 为 Active，交互任务退出码 0。
  服务器报告客户端具备 AVC 能力，未证明硬件编码。虚拟 VGA 1280 宽，
  nvidia-smi 报告 Display Active Disabled，未验证物理输出。
- `win-amd` 为 WIN-PCRPQQHE2IR。两机账户 SID、SSH 主机公钥、MAC、
  VARS、TPM 和差分盘均独立。AMD 硬件 ID 匹配 REV_D8，通用驱动报
  Code 10。amduw23e.inf 仅是扩展。装入 u0413053.inf 和随附组件后
  显示 Radeon 610M，但设备报 Code 43，DXGI 找不到硬件适配器。
  RDP 登录会话 2 Active，已设置 bEnumerateHWBeforeSW 和
  AVCHardwareEncodePreferred。该次会话不具备已验证的硬件加速。

### 610M 固件对照

原生配置重启后 Code 43 仍在。单独传入本机传统 VBIOS 也报 43。
将本机 VFCT 中的 PCI 地址从 08:00.0 调为 QMP 报告的 00:04.0，
更新表校验和并与 VBIOS 一起临时传入。Windows GetSystemFirmwareTable
能读到 44676 字节 VFCT，设备仍报 43。未保留该 ACPI 改动。

从[联想 LPCN44WW](https://download.lenovo.com/consumer/mobiles/lpcn44ww.exe)
读取匹配本机 DMI 版本的更新包，SHA-256
`aba82499ef63a5a8dbb8b3b70bcdaab8524b690fe15f90d9c4b9c7065c683c70`，
Get-AuthenticodeSignature 为 Valid，签发对象为 Lenovo。只用 7-Zip
解出 WinLPCN44WW.fd。用 UEFIExtract 0.40.0 提取 DXE 文件
`A8DAFB9B-3529-4E87-8584-ECDB6A5B78B6` 的 PE32 节正文
（`-m body -t 10`）。该模块 82240 字节，x64 EFI Boot Service Driver，
包含 AMD GOP X64 Rel Driver Rev.3.6.2 和 GOP 协议 GUID。
AmdGopConfigDrvDxe 是另一个配置模块。仅使用本机固件，不分发 ROM。

| 文件 | SHA-256 |
| --- | --- |
| amd.rom | `fec3c8c2132a87208362c0835480e5c8652b7747098ce251d8586cfc0266859c` |
| amd-gop.efi | `48e79f5bf7e3330d7fc1f35cd716e52735c8d0763cefc25bb8b937ecea4dee74` |
| amd-gop.rom | `43c50229361a3c7cb6fbce8e11ffa4ccbadd59eb28a8ad584ba7d5b17eb58c8e` |

在原机上用 edk2 202611 的 EfiRom 生成双镜像 PCI ROM，两段均为
1002:164e、Class 030000，传统段校验和为 0，EFI 段为最后一项。
不需要占用 PSP、USB 或宿主机音频设备。

```sh
EfiRom -o amd-gop.rom -b amd.rom -f 0x1002 -i 0x164e -l 0x030000 -ec amd-gop.efi
EfiRom -d amd-gop.rom
echo '43c50229361a3c7cb6fbce8e11ffa4ccbadd59eb28a8ad584ba7d5b17eb58c8e  amd-gop.rom' | sha256sum -c -
install -D -m 0444 amd-gop.rom /var/lib/qemu/images/rar8x-610m-gop.rom
```

传入组合 ROM 后，现场确认内屏显示 TianoCore。保留虚拟 VGA 时 Windows
在虚拟屏继续启动，内屏停在固件画面。移除虚拟 VGA 后 QMP 仅枚举
610M，Windows EDID 前 12 字节与本机 eDP 一致
（`00 ff ff ff ff ff ff 00 0e 6f 1b 16`）。通过 BootNext 再次重启宿主机，
首先启动仅带组合 ROM 和 610M 的客体，现场确认内屏显示 Windows
“Why did my PC restart?” 和 Next。此为 OOBE 恢复界面，证明固件和
Windows 设置画面可见。设备仍报 43，未验证加速桌面。

两台客体通过 QMP 键盘和虚拟显示完成 OOBE。复现时等初次检查更新
和自动重启完成，若出现上述恢复页面选择 Next，再在本地账户步骤使用
独立临时用户名、随机密码和随机安全问题答案。可选更新选 Update later。
等待桌面出现，确认内置 Administrator 密钥可用，再注销临时账户，
仅清理该账户对应的配置文件和用户。两机已执行清理，Administrator
仍启用。初始 OOBE 可能清除预先创建的 Administrator 配置文件，
测试程序建议放在 `C:\ProgramData\probe.exe`。

另从 [AMD 7945HX 驱动页](https://www.amd.com/en/support/downloads/drivers.html/processors/ryzen/ryzen-7000-series/amd-ryzen-9-7945hx.html)
取得 26.12.1 WHQL。厂商签名 Valid，包 SHA-256
`edfe13c5bc3f3c947f7d4e130f1d82bad10f94a79a950e94f7ef612444223106`。
7-Zip 解出 `Packages\Drivers\Display\WT6A_INF`，保留子目录，
用 pnputil 安装匹配 REV_D8 的 u0206915.inf。

### 成功配置与复用边界

- 32.0.21045.35002 在 Q35 根总线 00:03.0 仍报 43，
  `DEVPKEY_PciDevice_DeviceType` 为 0。组合 ROM、纯直通和
  `x-vga=on` 单独未解决问题。保持这些设置，改用独立
  `pcie-root-port` 后，Guest 设备位于 01:00.0，类型为 5，
  链路速率码 4、宽度 16，设备码 0。此变更只影响客体拓扑。
- 610M LUID 5a50，内屏 CSO161B，WMI 活动内置连接 2560×1600，
  现场确认可见 Windows 界面。RDP 会话 2 中的交互任务通过 12 轮
  D3D11、D3D12、Vulkan，DWM PID 5564 在该 LUID 的 3D 引擎
  Running Time 原始计数 6548340。未确认硬件视频编码。
- 11:58:50（北京时间）两机同时提交各 100 轮，610M 三项、RTX
  四项全部回读通过。RTX 在不同的 PCI 插槽间切换时曾报 Code 18，
  重装同一 INF 后恢复。最终保留 RTX 虚拟 VGA 和回环 VNC。
- 第一次成功后的 AMD 完整关机再启动报 43。集成版根端口在网卡之后
  创建，切回测试版先创建端口的顺序仍报 43。Windows pnputil
  重启设备后短暂为 0，实际探针未通过，随后重现 43。不能仅凭
  内核 reset done 或设备码判断可复用。
- 第 3 代已安装，UKI SHA-256
  `b8eeb7616bb24a396de7be6bc5087bd809700d7bfaefe665810627c74da8b2fd`。
  为保留最初恢复点，先在基线目录保存 generation2.efi，再将已核实的
  单卡镜像恢复到当前路径，由原有安装钩子完成轮换。未修改其他 EFI。
- 早于本次更改的基线和两次双卡启动都出现跨 CPU TSC 偏差，
  KVM 提示 SMP Guest 的 TSC 不可靠。未强行声明时钟稳定。

## 第 3 代并发与复位记录

2026-12-29 北京时间，QEMU 11.1.2，均手动启动。两台同时运行
[探针](probe.md)，每轮都要求各自硬件的 D3D11 和 D3D12 三角形回读、
Vulkan 缓冲区回读，RTX 还要求 CUDA 计算回读。Vulkan 未覆盖光栅化。
以下 LUID 仅列低位，用于关联当次 Windows 启动内的适配器。

| 时间 | 操作 | 结果 |
| --- | --- | --- |
| 12:05:31–35 | 宿主机启动后首次并发，610M 从 D3hot 进入 D0 | 两机各 100 轮通过，RTX 5c78，AMD 57f5 |
| 12:05:36–12:06:19 | RTX 在 Windows 内重启 | 期间 AMD 150 轮通过，重启后并发各 100 轮通过，RTX 55cd，AMD 57f5 |
| 12:06:33–12:07:23 | RTX 完整关机后重新启动 QEMU | AMD 持续可用，随后并发各 100 轮通过，RTX 5ce9，AMD 57f5 |
| 12:07:37–12:08:19 | AMD 完整关机后重新启动 QEMU | RTX 150 轮通过，AMD 01:00.0 报 43，DXGI 失败 |
| 12:12:18–20 | 通过 BootNext 重启宿主机后再次并发 | 各 100 轮通过，RTX 5c4d，AMD 586b |
| 12:12:21–12:13:15 | AMD 在 Windows 内重启，保留 QEMU 进程 | RTX 期间 200 轮、之后 100 轮通过，LUID 未变。AMD 再报 43，无硬件适配器 |
| 12:14:40–44 | 宿主机重新启动后并发 | 各 100 轮通过，RTX 55b2，AMD 5853 |
| 12:14:45–12:15:42 | AMD 正常时在 Windows 禁用设备，关机，重开 QEMU 后在 Windows 启用 | RTX 250 轮通过。AMD 启用时出现 IOMMU 页错误，复用失败 |
| 12:17:04–19 | 重新引导宿主机，单独运行 AMD | 设备码 0，活动内屏 2560×1600，单机 100 轮通过 |
| 12:17:51–56 | 启动 RTX 后再次并发 | 各 500 轮通过，RTX 5c6b，AMD 583a，退出码均为 0 |

12:07 的测试在关机前临时将 08:00.0 的 `power/control` 设为 `on`，
关机后仍为 D0，未能防止故障。已恢复为 `auto`。报错后在客体内
禁用设备、重启 Windows、启用设备也未恢复渲染。宿主机能正常 SSH，
QMP 仍报告 running。根因未确定，不将 43 直接归因于 D3 或总线复位。
独立 IOMMU 组 21 只证明 DMA 隔离。610M 的 `reset_method` 只有 bus，
同总线的 PSP 和 USB 仍在使用，禁止强制总线复位。

12:15 的对照中，关机后观察到 D3hot。12:15:38 内核针对 08:00.0
记录 10 条 `IO_PAGE_FAULT`，domain 0x0017，flags 0x0000，第一条地址
0x3d704e000。Windows 显示 Started，最初 DXGI 无硬件设备，随后 5 轮
回读通过，但 DMA 已报错。立即结束该组试验，正常关闭两台 Guest，
保留 `/root/rar8x-m0/amd-reenable-kernel`。不部署该做法或自动重试。

### 交付状态

第 3 代的 `task rar8x` 及 `task offline` 通过，包含 18 项回归测试。
最终启动 ID 为 `dd06d714-30e2-4ea3-b4b3-7aaafe3b61eb`，两台 QMP 均为
running，Windows 显卡设备码均为 0，SSH 和远程桌面服务在运行。基础盘
SHA-256 与 CS64 一致，两个 UKI 校验符合记录，非目标 EFI 文件和启动项
与基线一致。第 1 代 previous 路径尚未实际引导。最终启动未见
IO_PAGE_FAULT 或 AER 错误，systemd 失败单元为 0。

| 验收层次 | RTX 4060 Laptop | Radeon 610M |
| --- | --- | --- |
| initrd VFIO 绑定 | 通过，含音频 | 通过 |
| Windows 驱动 | 通过 | 宿主机启动后的首次使用通过 |
| 硬件渲染 | D3D11/12 通过，另有 Vulkan 传输和 CUDA | D3D11/12 通过，另有 Vulkan 传输和 RDP 会话 3D 活动 |
| 实际显示 | 仅虚拟 VGA 和 RDP，外部物理输出未验 | 现场确认 Windows 可见，内屏 EDID 和活动分辨率匹配，未跟踪逐帧 Present |
| 复位 | Windows 重启及关机再开通过 | 未通过，Code 43，另有页错误 |
| 双机并发 | 两机同时回读通过，RTX 停启时 AMD 可继续工作 | 首次使用时并发通过，跨 AMD 重启的稳定性未通过 |
