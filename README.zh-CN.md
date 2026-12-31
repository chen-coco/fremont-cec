# Fremont HDMI-CEC

[English](README.md) · **简体中文**

这是为 Valve Steam Machine（Fremont）开发的实验性 Linux 内核驱动。当嵌入式控制器（EC）未上报发送结果时，驱动会尝试恢复 CEC 端口，让下一条 HDMI-CEC 命令能够发出。最初那条命令的超时记录会保留。

**[下载 cros-ec-cec.ko](https://raw.githubusercontent.com/chen-coco/fremont-cec/main/cros-ec-cec.ko)** · [校验值](SHA256SUMS) · [源码](src/) · [许可证](COPYING)

> [!WARNING]
> 这是未签名的第三方内核模块。测试在 QEMU 和模拟 EC 硬件上完成，尚未经过实机验证。单独下载的模块不包含安装器或自动回滚功能。请保留官方驱动和现有安全设置，切勿强制加载。

## 检查兼容性

| 项目 | 此二进制文件的适用范围 |
| --- | --- |
| 设备 | Valve Fremont，x86-64，单 CEC 端口 |
| SteamOS 版本 | 3.9.10 |
| 完整内核版本 | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| 模块 | `cros_ec_cec` · `1.1.0-fremont` · 60,688 字节 |
| 官方 `cros-ec-cec.ko.zst` 的 SHA-256 | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |

在下载目录执行以下只读检查。命令不会安装或加载模块。

```bash
cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name
uname -m
uname -r
modinfo -F version ./cros-ec-cec.ko
modinfo -F vermagic ./cros-ec-cec.ko
sha256sum ./cros-ec-cec.ko
sha256sum "$(modinfo -n cros_ec_cec)"
```

下载的**未压缩**模块应具有以下 SHA-256 值。

```text
c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af
```

如果下载了完整仓库，可在仓库根目录执行 `sha256sum -c SHA256SUMS`，一起核对模块、源码和许可证。SteamOS 更新后，如果内核版本或官方驱动发生变化，请继续使用系统自带的新版驱动。本模块不会自动重新编译。

## 驱动如何恢复

- 发送超时或 EC 多次返回 BUSY 后，驱动可以在下一次写入前关闭再开启 CEC 端口，并恢复逻辑地址。两次恢复之间设有最短间隔。
- 音量按键按下后即使超时，对端也可能已经执行了操作。驱动会避免重复发送按下命令，并允许单独的松开命令继续发送。
- 注册逻辑地址时，只有明确收到 NACK 才能据此判定地址空闲。超时本身不足以占用地址。

在一次故障注入测试中，`40 71` 的发送状态为 `A0`，表示超时。接下来的 `40 04` 和 `4F 82 40 00` 均返回 `01`，表示发送成功。仅凭发送成功无法判断电视是否回复或音频是否恢复。

| 内核日志片段 | 含义 |
| --- | --- |
| `recovery cause=timeout` | 上一次发送未收到完成结果。 |
| `cause=busy` 或 `cause=claim` | EC 连续返回忙，或逻辑地址自轮询异常，触发了端口恢复。 |
| `off=0 on=0 restore=0` | 本次执行的操作返回成功。若 `mask=0000`，则没有需要写回的地址。还需检查下一条实际命令。 |
| `restore failed` | 发送已暂停。请重新启用 CEC 或重启并使用官方驱动。 |

## 测试范围

测试使用目标 SteamOS 内核、QEMU 和模拟 HDMI 连接，向 F7F0108 中 EC F01070 的 RO、RW 两区程序分别注入控制器事件。每个区域执行 58 个场景、255 个步骤。另对 123 个发送位置逐一模拟完成事件丢失，每次均验证下一条独立命令成功发送。内核故障注入测试通过了 86 项断言。

驱动不会改写 EC 固件。重开端口可能清除未读消息，过晚到达的通知仍有误配风险。仿真结果无法证明实机上的 ARC/eARC 音频链路稳定。

## 源码与构建

[驱动源码](src/cros-ec-cec.c) 基于 [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c)。恢复逻辑见 [fremont.h](src/fremont.h)。源码保留原作者和版权声明，修改部分使用 [GPL-2.0-or-later](COPYING) 许可证。

如需在本地构建，请将 `KDIR` 设为包含 `Module.symvers` 的匹配内核构建目录。参考环境为 GCC 16.1.1、GNU binutils 2.46 和 pahole 1.31。用普通用户在仓库根目录执行以下命令。输出位于 `src/`，不会覆盖仓库根目录中的预编译模块。

```bash
make -C "${KDIR:?Set KDIR}" M="$PWD/src" CC=gcc W=1 -j3 modules
strip --strip-debug src/cros-ec-cec.ko -o src/local.ko
modinfo -F vermagic src/local.ko
```

工具版本和编译路径会影响构建标识。仓库中的校验值对应本次提供的预编译文件。
