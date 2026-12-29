# rar8x 客体 GPU 探针

在有 x64 MSVC、Windows SDK 和 Task 的开发者终端中运行 `task windows:probe`。
`VULKAN_SDK` 指向含 `Include/vulkan/vulkan_core.h` 及配套头文件的目录。
也可以只将 Khronos Vulkan-Headers 的 `include` 目录放到 `dist` 下，再设置
`$env:VULKAN_SDK = (Resolve-Path dist).Path`。编译产物为 `dist/probe.exe`。

客体需有 Windows 的 DXGI、Direct3D 11/12、D3DCompiler 47 和厂商驱动提供的
Vulkan 1.1 或更高版本运行库。RTX 客体另需 NVIDIA CUDA 驱动。只复制可执行文件，
无需在客体安装 SDK。以下示例假定本地 SSH 别名已指向对应客体。

```powershell
scp -O dist/probe.exe win-rtx:probe.exe
scp -O dist/probe.exe win-amd:probe.exe
ssh win-rtx '.\probe.exe 10de:28e0 3'
ssh win-amd '.\probe.exe 1002:164e 3'
```

末尾的正整数是每项的重复次数，默认一次。探针按 PCI 厂商和设备 ID 选择 DXGI 硬件适配器，
拒绝软件适配器。通过 [Vulkan 的 deviceLUID](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceIDProperties.html)
和 [CUDA 的 cuDeviceGetLuid](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__DEVICE.html)
核对本次启动内的同一适配器。

| API | 每轮检查 |
| --- | --- |
| D3D11、D3D12 | 在交替的蓝色或绿色底图上绘制红色三角形，读回 64 × 64 纹理，检查中心和角落。 |
| Vulkan | 在图形队列提交缓冲区填充，等待栅栏，逐个核对 4096 个 32 位值。此项只覆盖传输命令。 |
| CUDA（仅 RTX） | 驱动编译内嵌 PTX，启动 256 个线程，逐个核对线程编号与本轮种子之和。 |

保存 GPU、LUID、每项的 `PASS` 或 `FAIL` 及退出码。全部通过返回 0，运行失败返回 1，参数错误返回 2。
并发测试在两个终端同时启动各自命令，调高重复次数使执行区间重叠，记录起止时间。
独立停启一台时，另一台应持续运行并通过回读，随后在重启的客体重新验证。
离屏结果不证明实际显示、RDP 合成或复位成功，仍需按[真机验收清单](install.md#6-真机验收清单)分别记录。
