# 真机验证

- [ ] 在 me4p 复用只读 Windows 11 IoT 26H2 基础镜像，验证 Intel VF 驱动、D3D11/12、Vulkan、wgpu、RDP 硬件图形和编码。
- [ ] 在 me4p 验证多个 VF 并发渲染、隔离、Guest Reset 与独立重启稳定性。
- [ ] 在 rar8x 外接独显布线的显示器，验证 RTX 客体可见输出与帧号。
- [ ] 在不复位共享总线的前提下排查 610M 再初始化的 Code 43 和 IO_PAGE_FAULT，解决后重验双机独立重启与并发回读。
- [ ] 在维护窗口从固件启动已保留的第 1 代 UKI，核对旧闭包、amdgpu DMCUB 日志和内屏恢复。
- [ ] 在 rar8x 排查基线已有的 ACPI PB2 与跨 CPU TSC 偏差。
- [ ] 采集两台 Guest 的 RDP 编码器事件，区分硬件渲染与硬件视频编码。
