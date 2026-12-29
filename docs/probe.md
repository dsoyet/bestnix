# Windows 硬件图形探针

## 在 CS64 编译

在有 x64 MSVC、Windows SDK 的 fxc.exe 和 Task 的开发者终端中运行。VULKAN_SDK 指向含
`Include/vulkan/vulkan_core.h` 及配套头文件的目录。还需支持 `-spirv` 的
[Microsoft DXC](https://github.com/microsoft/DirectXShaderCompiler/releases/tag/v1.10.2611)。
本机 Windows SDK 附带的 dxc.exe 未启用 SPIR-V，需优先使用独立版本。
以下示例使用 dist/Include 下的 Khronos Vulkan-Headers 和解压到 dist/dxc 的 DXC。

```powershell
$env:VULKAN_SDK = (Resolve-Path dist).Path
$env:PATH = "$(Resolve-Path dist/dxc/bin/x64);$env:PATH"
task windows:probe
Get-FileHash dist/probe.exe
```

Task 从[同一份 HLSL](../windows/probe.hlsl)生成 Direct3D 字节码和 Vulkan SPIR-V，
再编译 [probe.cpp](../windows/probe.cpp)。只向客体复制 `dist/probe.exe`。
客体需要 DXGI、Direct3D 11/12 和厂商驱动的 Vulkan 1.1 或更高版本运行库，NVIDIA 客体另需 CUDA 驱动。
[wgpu 渲染与回读](wgpu.md)由独立二进制验证，同一客体、同一次启动内传入下述 LUID。

## 客体内运行

```powershell
.\probe.exe 8086:a7a0 500 --seed 101 --batch 500 --seconds 1800 --json
.\probe.exe 10de:28e0 3
.\probe.exe 1002:164e 3
```

按 PCI 厂商和设备 ID 选择 DXGI 硬件适配器，拒绝软件适配器。Vulkan 还要匹配
[deviceLUID](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceIDProperties.html)
并排除 CPU 设备，CUDA 使用 [cuDeviceGetLuid](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__DEVICE.html)。
重启后重新枚举。硬件设备存在和厂商驱动 Code 0 均需在 Windows 另行检查。

| API | 每轮证据 |
| --- | --- |
| D3D11、D3D12 | 绘制两个三角形组成的红色方块，复制渲染目标，映射后核对全部 64 × 64 个 RGBA8 像素。 |
| VulkanBuffer | 在图形队列提交缓冲区填充，等待栅栏，逐个核对 4096 个 32 位值。仅覆盖传输命令。 |
| VulkanRaster | 创建图形管线和颜色附件，执行 vkCmdDraw，复制图像到主机可见缓冲区，等待栅栏并核对全部 4096 个像素。 |
| CUDA（仅 NVIDIA） | 驱动编译内嵌 PTX，启动 256 个线程，逐个核对线程编号与本轮种子之和。 |

各 API 在独立线程运行。每个客体应指定不同的 `--seed`。种子和轮号决定背景色和传输值，
中心 32 × 32 像素始终为红色。第二位置参数指定每项最少轮数，默认 1。`--seconds` 要求每项
运行指定秒数，满足轮数和时长后才完成。`--batch N` 每 N 轮输出一次，最后一批可不足 N。
同级 VM 复位期间用 `--stop-file NAME`，确保启动前文件不存在，恢复后由控制端创建。
达到最低轮数后，每批末尾检测文件，发现文件可提前结束计时。省略时长时，停机文件模式上限为
24 小时。控制端仍须设置外部超时，避免驱动挂起阻塞测试。

`--json` 输出 JSON Lines，每行一个 API 的一批结果，行顺序不固定。`luid` 为高位在前的
16 位十六进制字符串。`start_ms` 和 `end_ms` 是 Unix UTC 毫秒，跨机判断重叠需校正时钟误差。
`elapsed_ms` 为该批的单调时钟耗时。`mean_ms`、`p95_ms` 和 `p99_ms` 计入每轮命令录制、
提交、同步和 CPU 校验，百分位使用最近秩。每个 API 最后一行另有 `total_mean_ms`、
`total_p95_ms` 和 `total_p99_ms`，全程百分位根据微秒直方图计算。
失败行含 `ok=false` 和 `error`。全部通过返回 0，失败返回 1，参数错误返回 2。
验收时核对退出码、每项轮数、适配器、种子和实际运行区间，单批成功不能证明完整验收。

## RDP 可视验证

在已登录的交互 RDP 会话内打开 PowerShell，确认当前 Session ID，执行以下命令。

```powershell
(Get-Process -Id $PID).SessionId
.\probe.exe 8086:a7a0 60 --window --seconds 30 --seed 101 --json
```

`--window` 在同一块硬件上用 D3D11 翻转交换链显示已回读的图案。窗口模式计入 Present 等待，
单独记录，避免与离屏吞吐比较。应同时记录窗口变化、DWM 对应适配器和 GPU 引擎活动，
在 RDP 服务事件及视频编码引擎计数器中另核对 AVC 硬件编码。离屏图像、策略开关或可见
窗口均不能单独证明 DWM、编码器或独立复位通过。

## me4p 实机测试

在 CS64 仓库根目录执行。使用 Python 3.11+、uv、OpenSSH 与运维密钥。先分别核实宿主机及各客体 SSH 指纹，将宿主机记录放入 `dist/me4p_hosts`，按 `[127.0.0.1]:31022` 至 `:31028` 存客体记录到 `dist/vf_known`。也可传入 `--host-keys` 和 `--guest-keys`。将两个编译好的 exe 放入每台 Administrator 的 SSH 默认工作目录。主机和客体均须能通过公钥非交互登录。工具不会安装驱动或初始化磁盘。

```powershell
task me4p:status
task me4p:probe -- --vf 0 --seconds 15
task me4p:concurrent -- --count 2 --seconds 15 --baseline <单机目录>/summary.json
task me4p:concurrent -- --count 4 --seconds 15 --baseline <单机目录>/summary.json
task me4p:concurrent -- --count 7 --seconds 1800 --rounds 500 --baseline <单机目录>/summary.json
```

`--count` 从 VF0 开始选择已启动的客体。对比前核对宿主机 boot ID。各机种子不同，四个 API 并发，每批 500 轮。多机按最大时钟采样耗时另加 15 秒余量，按各机 SSH 时钟偏差上下界保守计算共同区间。wgpu 在四项结束后核验相同 LUID。查看 `dist/me4p/<动作>-<时间>/events.jsonl` 中的设备、引擎、主机资源、内核和每批进度，汇总见 `summary.json`。运行中途失败时保留日志，先排查故障再启动新一轮。

以下命令会正常重启或关闭客体，须先保存工作。全体已启动时使用。省略 `--vf` 会依次覆盖七台。批量模式交替逆序和正序开机。

```powershell
task me4p:restart-test -- --mode reboot --vf 0 --cycles 3
task me4p:restart-test -- --mode power --cycles 3
task me4p:restart-test -- --mode batch --cycles 2
```

重启检查包含 RDP X.224 协商、SSH 登录、Windows 启动时间、身份、驱动、QMP、KVM、QEMU PID 和实际回读。关机后还检查旧进程退出、组文件和权限释放。独立测试要求其余六台在重启前、期间和恢复后均有成功回读。RDP 协商只验证服务返回，交互登录另测。

```powershell
pwsh -NoProfile -STA -File windows/rdp.ps1 -Index 0 -Seconds 15 -RotatePassword
```

此命令会更换指定客体 Administrator 密码。仅在测试机执行。使用临时内存密码通过 SSH 隧道登录交互 RDP 会话，采集可见窗口探针、DWM、TermService 和编码器事件。使用者可通过交互式 SSH 执行 `net user Administrator *` 自行设置新密码。勿在命令行或日志中放入密码。
