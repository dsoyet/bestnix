# bestnix

仓库保留 `aliyun` 和 `ovh`，另提供两套无桌面 NixOS 虚拟化宿主机。新宿主机仅导入 [hosts/base.nix](hosts/base.nix) 和本机模块，不继承云端服务。设计见 [SPEC.md](SPEC.md)。

| Flake 配置 | 预期设备分配 | 站点入口 |
| --- | --- | --- |
| `me4p` | Linux 6.18 + [i915 SR-IOV 2026.11.26](https://github.com/strongtz/i915-sriov-dkms/tree/2026.11.26)，宿主机保留 PF，客体按索引取得 VF | [me4p-site.nix](hosts/me4p-site.nix) |
| `rar8x` | 无宿主机显示，RTX 4060 Laptop 和音频交给 `win-rtx`，Radeon 610M 交给 `win-amd` | [amd-site.nix](hosts/amd-site.nix) |

[me4p](docs/me4p.md) 使用 enp2s0、专属 PARTUUID 和直启 UKI，将 7 个 VF 分别分配给 `win-vf0` 至 `win-vf6`。每台手动启动，4 vCPU、8 GiB、独立 TPM、VARS 和覆盖盘。部署前先准备本机 GOP 与只读基础镜像，查看[驱动对照](docs/gpu-compat.md)及[实机验收命令](docs/probe.md)。两台设备的安装前检查见[安装与验收指南](docs/install.md)。

[rar8x](hosts/rar8x.nix) 使用专属 PARTUUID、运维公钥和直启 UKI，仅适用于该设备。两台客体均手动启动，数据目录为 `/var/lib/qemu/`。双卡并发渲染已通过，**610M 在同一次宿主机启动中无法可靠复用**。重启客体前先读[镜像、实测与恢复说明](docs/rar8x.md)和[兼容性约束](docs/gpu-compat.md)。

## 开发与验证

在支持 Flakes 的 x86_64 Linux 工作副本运行。已配有 Go Task 时可用左列命令，右列可直接在仓库 Smolfile 提供的 Nix 环境中执行。首次获取锁定输入与二进制缓存需要联网。测试不访问生产服务器。

| Task | 等价 Nix 命令 |
| --- | --- |
| `task test` | `nix flake check --no-update-lock-file -L` |
| `task build` | `nix build --no-update-lock-file --no-link --print-out-paths .#nixosConfigurations.me4p.config.system.build.toplevel .#nixosConfigurations.me4p.config.system.build.uki .#nixosConfigurations.rar8x.config.system.build.toplevel .#nixosConfigurations.rar8x.config.system.build.uki` |
| `task offline` | `nix build --offline --no-link --rebuild -L .#checks.x86_64-linux.offline` |

`task me4p` 构建驱动、系统闭包和 UKI，检查模块加载路径、内核参数和 init。与 `task rar8x` 一样，包含 Nixfmt、Statix 和离线测试。

`task fmt` 格式化新增的 Nix 配置和 Flake。修改或新建文件后将所需文件加入 Git 索引，确保 Flake 能看到它们。

- [Flake 检查](tests/checks.nix)覆盖 nixfmt、Statix、四台主机求值、两个外部模块的 vermagic 与证书、资源冲突断言和示例 systemd 单元。示例使用合成 PCI 清单，禁止部署其测试闭包。
- 首次通过 `task test` 后可断网运行 `task offline`，重跑模拟 sysfs、QMP、磁盘与状态测试和真实 QEMU TCG 冒烟测试。TCG 使用测试 CPU、OVMF、swtpm、空白磁盘和只读占位光盘。它不验证实际 GPU、客体驱动或图形性能。
- `task build` 构建两个宿主机系统，不激活配置。后续真机任务见 [TODO.md](TODO.md)。

## 声明客体

将下列片段加入站点模块可创建独立的 Linux VM。安装介质由管理员提供。Windows 参考 [Intel 三客体](examples/intel.nix) 和 [NVIDIA 多功能设备](examples/amd.nix)。

```nix
virtualisation.qemuVMs.linux01 = {
  enable = true;
  autoStart = false;
  memoryMiB = 4096;
  vcpus = 4;
  sockets = 1;
  threads = 2;
  disk = { format = "qcow2"; sizeGiB = 40; };
  installISO = "/var/lib/qemu/iso/linux.iso";
  vncDisplay = 5;
  network.forwards = [ { hostPort = 10022; guestPort = 22; } ];
};
```

- [VM 参数](modules/vm.nix)中每个插槽核心数为 `vcpus / (sockets * threads)`，须整除。支持 `raw` 与 `qcow2`。USB 用 `usb = [ { bus = 1; port = "2.3"; id = "abcd:1234"; } ];` 描述，数值仅示意。用 `lsusb -t` 和 `lsusb` 核实物理端口与设备。扩展参数仅支持 `-S` 和 `-no-reboot`。
- [网络](modules/network.nix)默认使用 QEMU 用户网络，转发和 VNC 仅监听 IPv4 回环地址。MAC 由主机名和客体名生成，改名前如需保留请设置 `network.mac`。指定 `network.bridge` 后由 networkd 创建归属于客体账号的 TAP，启动时等待接桥。物理口、地址和路由由站点管理。
- [Intel](modules/intel.nix) 以 `vfIndex` 分配 VF。[通用 PCI](modules/pci.nix) 以 `pci` 列表分配完整 IOMMU 组。默认拒绝剥离已被其他驱动使用的设备。停机释放设备节点权限，保留 VFIO 绑定。无自动宿主驱动回绑。

## 运维

在已激活的宿主机上用管理员权限执行。仅新盘需要 `vm init`。VNC 示例使用 SSH 转发本地 5905 到宿主机 5905。多用户主机需限制本地登录，回环端口没有额外 VNC 认证。

```sh
vm-doctor
vm list
vm init linux01
vm start linux01
vm status linux01
vm args linux01
vm qmp linux01 query-status
vm stop linux01
journalctl -u qemu-vm-linux01
```

QEMU 直接由 `qemu-vm-<name>.service` 监督，使用独立账号 `qemu-<name>`。启动时验证状态文件与设备，等待 QMP 就绪。管理命令可通过 SSH 调用。QMP 参数为 JSON 对象，例如 `vm qmp linux01 query-block` 查询块设备。仅向可信管理员授予原始 QMP 权限。`vm reset` 等价于硬复位，有数据丢失风险。

正常关机使用 QMP。超时后由 systemd 终止进程。配置变更通常在下次启动生效，需主动安排 `systemctl restart qemu-vm-linux01`。内核、早期绑定和 VF 数量变更要安排宿主机重启。删除声明不会删除持久化数据。
