# 真机验证

- [ ] 在 rar8x 维护窗口验证冷启动后 NixOS 项与顺序能否保留，复查异常复位前后的 journal、pstore 和供电记录。

- [ ] 在 me4p 维护窗口完成各 VF 三次 Windows 内部重启和三次完整停启，核对六台同伴全过程回读及独立 lease 释放。
- [ ] 在 me4p 交换顺序完成两轮批量停启，再在无 BootNext 时重启宿主机，核验 BootCurrent 为 0001、BootOrder 仍为 `0001,0002,0000,0006,0005,0004`，检查第 4 代、TPM、VARS、身份、手动启动和渲染。
- [ ] 在 me4p 空闲时进行更长时间稳定性测试和可重复的 1/2/4/7 路并发性能对比，记录尾延迟、资源竞争及实际磁盘增长。
- [ ] 在 rar8x 外接独显布线的显示器，验证 RTX 客体可见输出与帧号。
- [ ] 在不复位共享总线的前提下排查 610M 再初始化的 Code 43 和 IO_PAGE_FAULT，解决后重验双机独立重启与并发回读。
- [ ] 在维护窗口从固件启动已保留的第 1 代 UKI，核对旧闭包、amdgpu DMCUB 日志和内屏恢复。
- [ ] 在 rar8x 排查基线已有的 ACPI PB2 与跨 CPU TSC 偏差。
- [ ] 采集两台 Guest 的 RDP 编码器事件，区分硬件渲染与硬件视频编码。

## Standalone UKI (separate authorization required)

- [ ] Verify target firmware UKI size limits, wired NIC firmware, storage drivers and early-boot memory headroom on hardware.
- [ ] Test Windows shutdown, NTFS3 handoff, shared project permissions and QCOW2 read/write integrity on a disposable data volume.
- [ ] Verify signed image selection and rollback with two generations, plus persistent SSH host identity independent of the data disk.
