# Windows wgpu 图像回读

在 CS64 的 x64 MSVC 环境用 Rust 构建。依赖版本锁定在
[`Cargo.lock`](../windows/wgpu/Cargo.lock)。本次构建使用 Rust 1.101.0 和 wgpu 26.0.1。

```powershell
cargo rustc --release --locked --manifest-path windows/wgpu/Cargo.toml --target-dir dist/wgpu-build -- -C target-feature=+crt-static
if ($LASTEXITCODE) { throw "wgpu build failed" }
Copy-Item dist/wgpu-build/release/wgpu-probe.exe dist/wgpu-probe.exe
```

将 `dist/wgpu-probe.exe` 与 [probe.exe](probe.md) 放在客体同一目录。
在同一客体、同一次启动内获取 probe.exe 报告的 DXGI LUID，按高位在前的
16 位十六进制字符串传入。重启后重新获取。例中 `$luid` 为本次实测值。

```powershell
.\wgpu-probe.exe 8086:a7a0 500 101 $luid
```

参数依次为 PCI 厂商与设备 ID、轮数（默认 1）、无符号 32 位十进制种子
（默认 0）和可选的 LUID。省略 LUID 只用于独立排查。七机并发时各客体采用
不同种子。程序仅启用 DX12 后端，核对 wgpu 适配器与 DXGI 硬件 ID，
排除 CPU 与 DXGI 软件适配器，再匹配传入的 LUID。

每轮用 WGSL 光栅化全屏三角形，在 64 × 64 的 RGBA8Uint 纹理上编码
种子、轮号和像素坐标。提交复制命令并等待映射，CPU 检查全部 4096 个像素。
任一失配或设备错误即非零退出，调用方还须设置进程超时。通过时标准输出为
单行 JSON，包含 `status`、`pci`、`luid`、`rounds`、`seed` 和
`mean_ms`、`p95_ms`、`p99_ms`。以每轮编码到 CPU 校验完成的墙钟时间
计算，百分位按最近秩取样。此项只验收离屏 wgpu 渲染和回读，
RDP 桌面、视频编码和原生 Vulkan 须独立验证。
