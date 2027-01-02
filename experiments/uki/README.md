# NixOS 自包含 UKI 实验

2027-01-02，范围为 dsoyet/intent 的 spec/personal-computing.md §7.2–7.6 中的虚拟机启动与 Home 探索。未激活任何宿主配置。

## 复现

在 x86_64 Linux 上准备 Nix（启用 nix-command）、Task、Bash、OpenSSH 客户端和 GNU coreutils。验收还需要访问 /dev/kvm。仓库根目录执行以下命令。

```sh
task uki:test
# 要保留 SSH 管理权限，请在测试后使用自己的单行公钥重新构建
task uki:build UKI_PUB=/absolute/path/admin_ed25519.pub
```

两个任务都写入 `dist/uki/BOOTX64.EFI`。测试每次创建新密钥，退出即销毁私钥，测试产物只适合复核启动。传入的公钥会授权 share 无密码 sudo。私钥不传给 Nix。仅测试用的回环 SSH 连接跳过主机密钥校验，来宾每次启动重新生成主机密钥。

构建只读取 flake.lock 中的 nixpkgs，版本 78fb3452a814698039a509beb013a682a82c3a01。使用官方 minimal 与 installer/netboot/netboot.nix，将 boot.uki.settings.UKI.Initrd 指向 netbootRamdisk/initrd。官方 UKI 模块生成内核、init=、启动参数和 systemd-stub。初始 initrd 后追加系统闭包的 SquashFS，使用 zstd 8。无需 PXE 服务。ESP 不挂载，禁用依赖可写 ESP 的 systemd-boot-random-seed 服务。保留系统正常随机数机制。

## 实测

QEMU 11.1.2，Q35/KVM，2 vCPU，3072 MiB，OVMF 202611，Linux 6.18.70。500 MiB 只读 GPT 磁盘上仅有一个 498 MiB FAT32 ESP，只放置 `EFI/BOOT/BOOTX64.EFI`。没有 -kernel、-initrd、共享目录或外部系统盘。数据测试另挂一块 128 MiB 的临时 VirtIO 裸盘。

| 对象 | 字节 | MiB |
|---|---:|---:|
| toplevel 递归 NAR 大小 | 947856736 | 903.95 |
| SquashFS（含注册清单） | 415776768 | 396.52 |
| 单文件 UKI | 455955456 | 434.83 |

mksquashfs 报告未压缩文件系统 920684.75 KiB，压缩后为原来的 44.10%。NAR 与文件系统的计量方式不同。EFI 小于 FAT32 单文件上限 4294967295 字节，已实际复制并启动。SHA-256 为 `9a5e0d541ed7bd17832529710006c98f9e6959dfa15560f232c059e165919e61`。更换公钥会改变摘要。

| 场景 | boot_id 前缀 | systemd | SSH 秒 | 系统秒 | 已用 MiB |
|---|---|---|---:|---:|---:|
| 无盘冷启 | d464f46c | running | 16.867 | 9.755 | 784.5 |
| 无盘重启 | aeed865c | running | 21.335 | 9.084 | 787.4 |
| 空白盘冷启 | be08bb90 | running | 17.166 | 10.093 | 777.9 |
| 同名 FAT冷启 | 2e931506 | degraded | 12.124 | 8.172 | 811.7 |
| NTFS冷启 | 48de0123 | running | 13.004 | 9.065 | 792.3 |
| NTFS重启 | 93216057 | running | 32.833 | 8.039 | 785.3 |

SSH 时间从启动 QEMU 或发出重启请求起算，到首次读取新 boot_id 为止，包含固件和轮询耗时，重启还包含 1 秒定时延迟。系统时间取 systemd-analyze 的 kernel + initrd + userspace。内存按 SSH 登录后 MemTotal 减 MemAvailable 估算，包含内存盘，未测启动峰值。每行一次观测。

- PID 1 为 systemd，UEFI 目录存在。networkd 通过 DHCP 获取 10.0.2.15，默认网关 10.0.2.2。使用 share 公钥执行 lsblk、findmnt、sudo losetup 和 Nix 操作。网络测试范围为 DHCP、默认路由和 SSH。
- 根为 tmpfs。loop0 的后端是从 initrd 解包的 squashfs.img，切根后显示 deleted，仍由 loop 持有。/nix/.ro-store 为 SquashFS，/nix/.rw-store 为 tmpfs。/nix/store 上有可写 overlay 和 Nix 的只读保护挂载。nix-store --add 创建的文件在上层可读，重启后消失。
- 无盘和空白盘时 Home 留在 tmpfs。同名 FAT 卷导致 home-share.mount 单独失败，systemd 显示 degraded，仍能 SSH 管理。nofail、3 秒设备等待和 5 秒挂载超时限制常规故障影响。未模拟内核 I/O 卡死。
- 卷标 SHARE 的 NTFS 由内核 ntfs3 挂载，uid=1000、gid=100、umask=0077、nodev、nosuid。share 写入 ~/probe 并同步，重启后读回 persisted。SSH 授权只取自 /etc，数据盘内容仍可能影响用户 Shell，真机应使用可信数据卷和稳定标识。

## 后续边界

单文件可按版本并存，选择对应 EFI 即选择该闭包。尚未验收双版本切换、Secure Boot 或真机固件加载限制。真机前先确认启动峰值、网卡固件和存储驱动，规划独立于数据盘的 SSH 主机身份。避免挂载 Windows 休眠中的卷。Windows 互写、QCOW2、Nushell 和开发桌面环境另行验收。本阶段默认 Bash。
