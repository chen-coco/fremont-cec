# Fremont HDMI-CEC

[English](README.md) · **简体中文**

这是为 Valve Steam Machine（Fremont）开发的实验性 Linux 内核驱动。当嵌入式控制器（EC）未上报发送结果时，驱动会尝试恢复 CEC 端口，让下一条 HDMI-CEC 命令能够发出。最初那条命令的超时记录会保留。

**[桌面一键安装包](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/Fremont-CEC-3.9.10-v1.1.0.zip)** · [单文件离线安装器](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/install.sh) · [单独下载模块](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/cros-ec-cec.ko) · [发布说明](https://github.com/chen-coco/fremont-cec/releases/tag/v1.1.0) · [源码](src/) · [许可证](COPYING)

[桌面和脚本安装](#install) · [纯命令手动加载](#manual) · [为其他内核重新编译](#rebuild)

> [!WARNING]
> 这是未签名的第三方内核模块。已在 QEMU 和模拟 EC 上验证，尚未在真实 Steam Machine 上测试。请保留官方驱动和现有安全设置，切勿强制加载。预编译模块**只适用于下表列出的完整内核版本**。

## 适用范围与校验值

| 项目 | 此二进制文件的适用范围 |
| --- | --- |
| 设备 | Valve Fremont，x86-64，单 CEC 端口 |
| SteamOS 版本 | 3.9.10 |
| 完整内核版本 | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| 模块 | `cros_ec_cec` · `1.1.0-fremont` · 60,688 字节 |
| 官方 `cros-ec-cec.ko.zst` 的 SHA-256 | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |

下载的**未压缩**模块应具有以下 SHA-256 值。

```text
c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af
```

在完整仓库或解压后的桌面包根目录执行 `sha256sum -c SHA256SUMS`，可核对脚本、模块、源码和说明文件。Release 页面提供的 `SHA256SUMS.txt` 用于校验单独下载的附件。文件哈希用于核对内容一致性，本版本没有数字签名。

<a id="install"></a>

## 安装并启用自动回滚

请在 Valve Fremont 的桌面模式操作，准备好 SteamOS 账户的 `sudo` 密码。安装过程离线完成，无需编译，也不用关闭系统只读保护。如果已安装旧版，请先执行 `sudo bash /var/lib/fremont-cec/manage uninstall`，重启确认官方驱动已绑定后再装本版。

### 方式一 · 桌面快捷方式

1. 下载上方的**桌面一键安装包**，完整解压并保留目录结构。在 Dolphin 文件管理器中打开 `desktop/` 文件夹。
2. 运行 **1-Install.desktop（安装并试用一次）**，按提示输入密码。保存工作，正常重启，进入一次试用。
3. 打开 **2-Status.desktop（查看状态）**，确认驱动为 `1.1.0-fremont` 且 CEC 设备已绑定。测试音量单击、长按、松开、切换信源、声音和睡眠恢复。
4. **不确认就再重启一次，自动恢复官方驱动。** 只有试用正常且需要长期启用时，才运行 **3-Confirm.desktop（试用正常后长期启用）**。

**4-Rollback.desktop（回滚）** 会停用补丁并保留文件，**5-Uninstall.desktop（卸载）** 会移除本包。二选一，操作后重启。若桌面没有提供运行快捷方式的选项，请使用下面的终端命令。

### 方式二 · 单文件离线脚本

将 [install.sh](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/install.sh) 下载到独立目录，或使用解压包内的同名文件。在文件所在目录打开终端，按顺序校验、检查并安装。任一检查失败，后面的命令就不会执行。

```bash
echo '36e968c38f7e55307e9c7fa4de9f91f337a306848cccc1b7ea24dc40b2bc6ad8  install.sh' | sha256sum -c - &&
sudo bash ./install.sh check &&
sudo bash ./install.sh install
```

脚本会安排下次启动试用一次，不会在当前桌面切换驱动或强制重启。**正常重启一次**，然后检查实际驱动和绑定状态。

```bash
sudo bash /var/lib/fremont-cec/manage status
```

试用期间应显示 `当前驱动  1.1.0-fremont`、`CEC 设备已绑定` 和 `下次启动  原驱动`。如果实测正常，执行下面的命令保留补丁。否则无需确认，直接再重启一次即可。

```bash
sudo bash /var/lib/fremont-cec/manage confirm
```

安装器默认跟随系统语言，所有操作都可加 `--lang zh-CN` 或 `--lang en` 指定语言。查看帮助不需要管理员权限。

```bash
bash ./install.sh --lang zh-CN --help
bash ./install.sh --lang en --help
```

### 回滚、卸载与重新试用

| 目的 | 安装后执行的命令 | 操作结果 |
| --- | --- | --- |
| 回滚 | `sudo bash /var/lib/fremont-cec/manage rollback` | 停用服务并保留文件，重启后使用官方驱动。 |
| 卸载 | `sudo bash /var/lib/fremont-cec/manage uninstall` | 移除本包和服务，重启后使用官方驱动。 |
| 再次试用 | `sudo bash /var/lib/fremont-cec/manage trial` | 下次开机再试用一次。 |

在解压目录也可以执行 `sudo bash ./rollback.sh` 或 `sudo bash ./uninstall.sh`，二选一。当前正在使用的驱动会保留到重启。

[开机服务](installer/fremont-cec.service) 在用户登录前运行。[管理脚本](installer/manage.sh) 在切换驱动**之前**就会消耗这次启动请求。兼容性检查不通过时保留官方驱动。加载或绑定失败时，会尝试当次恢复官方驱动。只有已确认长期启用且本次绑定成功，才会重新安排下次启动。声音、画面和遥控器是否正常仍需手动验证。

本包使用 `/var/lib/fremont-cec/`、`/etc/systemd/system/` 下的服务和启动链接，以及 `/run/` 下的运行锁。不会改写磁盘上的官方模块、固件或 initramfs。系统升级后请重新检查状态。如果内核或官方驱动变化，需要重新评估兼容性。

如果启动菜单支持编辑内核命令行，可临时添加 `fremont_cec.disable=1`，**仅跳过这一次启动**，已确认的设置仍然保留。需要持续停用时请执行回滚或卸载。以下命令查看当前启动的日志。如果保留了上次启动的日志，可将 `-b` 改为 `-b -1`。

```bash
sudo journalctl -b -u fremont-cec.service --no-pager
sudo journalctl -b -k --no-pager | grep -Ei 'fremont-cec|cros.ec.cec|error writing CEC'
```

<a id="manual"></a>

## 不使用脚本，手动安装到本次运行的内核

适合希望直接执行 [kmod 命令](https://man7.org/linux/man-pages/man8/insmod.8.html) 的用户。只需下载 [cros-ec-cec.ko](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/cros-ec-cec.ko)。以下操作不会运行安装脚本、创建开机服务或覆盖 `/usr` 下的文件。**只在本次启动有效**，需要长期启用时请选择上面的试用方式。

请从官方驱动开始，在没有 CEC 客户端占用的维护环境中操作，确保没有已安排的试用或长期启用状态。切换过程中 CEC 会暂时中断。设备正忙或内核不允许未签名模块时，请停止操作。保留现有[模块验签](https://docs.kernel.org/admin-guide/module-signing.html)、内核锁定和 LoadPin 策略。

**1. 核对设备和文件。** 在模块所在目录打开 Bash，对照上方兼容性表检查输出。两行 vermagic 必须相同，最后一行的模块引用计数必须为 `0`。

```bash
cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name
uname -m
uname -r
modinfo -F version ./cros-ec-cec.ko
modinfo -F vermagic ./cros-ec-cec.ko
modinfo -F vermagic cros_ec_cec
sha256sum ./cros-ec-cec.ko
sha256sum "$(modinfo -n cros_ec_cec)"
cat /sys/module/cros_ec_cec/refcnt
```

**2. 临时加载。** 请将下面的命令整段粘贴执行。只有前面的检查全部通过，才会卸载内存中的官方模块。若新模块加载失败，最后一行会尝试重新加载官方模块。切勿加 `--force`。

```bash
test "$(uname -m)" = x86_64 &&
test "$(uname -r)" = 7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2 &&
test "$(cat /sys/class/dmi/id/sys_vendor)" = Valve &&
test "$(cat /sys/class/dmi/id/product_name)" = Fremont &&
test "$(cat /sys/module/cros_ec_cec/srcversion)" = BB4E55917AAF56D16A06438 &&
test "$(cat /sys/module/cros_ec_cec/refcnt)" = 0 &&
test "$(cat /proc/sys/kernel/modules_disabled)" = 0 &&
sudo test ! -e /var/lib/fremont-cec/armed &&
test "$(modinfo -F vermagic ./cros-ec-cec.ko)" = "$(modinfo -F vermagic cros_ec_cec)" &&
echo "025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024  $(modinfo -n cros_ec_cec)" | sha256sum -c - &&
echo 'c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af  cros-ec-cec.ko' | sha256sum -c - &&
sudo rmmod cros_ec_cec &&
{ sudo insmod ./cros-ec-cec.ko || sudo modprobe cros_ec_cec; }
```

**3. 确认绑定。** 加载命令成功后，仍需确认驱动绑定到了设备。应同时看到 `1.1.0-fremont`、类似 `/dev/cec0` 的 CEC 设备和指向 `/sys/module/cros_ec_cec` 的路径。仅看到文件校验通过还不够。

```bash
cat /sys/module/cros_ec_cec/version
ls -l /dev/cec*
readlink -f /sys/bus/cec/devices/cec*/../driver/module
```

**4. 恢复官方驱动。** 正常重启即可。如果已加载补丁且设备空闲，也可以执行下列命令，确认官方模块源码版本是 `BB4E55917AAF56D16A06438` 且 CEC 设备存在。若没有加载任何驱动，请执行 `sudo modprobe cros_ec_cec`。设备正忙或仍未出现时请重启，不要强制卸载。

```bash
sudo rmmod cros_ec_cec && sudo modprobe cros_ec_cec
cat /sys/module/cros_ec_cec/srcversion
ls -l /dev/cec*
```

<a id="rebuild"></a>

## 为其他内核版本重新编译

发布版安装器严格校验完整内核版本、官方模块和内嵌文件。本地重新编译不会改变这些校验。请先检查 Valve 是否已修复问题，适配和验证期间继续使用新版官方驱动。

**1. 确定目标内核。** 在目标 Steam Machine 上执行下列命令，记录完整内核版本和官方模块所属软件包。不能只看版本号的前三段。

```bash
TARGET=$(uname -r)
KDIR="/usr/lib/modules/$TARGET/build"
printf '%s\n' "$TARGET" "$KDIR"
pacman -Qo "$(modinfo -n cros_ec_cec)"
```

**2. 准备完全匹配的头文件。** 在 x86-64 Linux 构建环境中，将 `TARGET` 设置为第一步记录的完整字符串。如果已有对应的 `KDIR` 构建目录，可以跳过解压。否则，从相应的 Valve 仓库（如 [3.9](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/) 或 [3.10](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.10/os/x86_64/)）取得与内核软件包**版本和修订号**一致的 `linux-neptune-XX-headers`，先用可信的发行版密钥环验证软件包签名。[3.9.10 头文件示例](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst) 只适合上表对应的 7.2.15 内核。

将 `ARCHIVE` 设为本地头文件包的完整路径。以 3.9.10 为例，可设置 `ARCHIVE="$HOME/Downloads/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst"`。使用普通用户解压到独立目录，无需改写系统镜像。

```bash
headers=$(mktemp -d /var/tmp/fremont-headers.XXXXXXXX)
tar --zstd -xf "$ARCHIVE" -C "$headers"
KDIR="$headers/usr/lib/modules/$TARGET/build"
```

对照内核配置检查编译工具版本。请在构建环境准备匹配的 GCC、make、binutils、kmod、libelf、zstd、pahole 及其开发依赖。SteamOS 默认镜像可能缺少这些工具。

```bash
cat "$KDIR/include/config/kernel.release"
grep -E '^CONFIG_(CC_VERSION_TEXT|PAHOLE_VERSION)=' "$KDIR/.config"
gcc --version | head -n 1
pahole --version
```

**3. 使用新目录编译。** 保留上面的 `KDIR` 和 `TARGET`，在完整仓库根目录用 Bash 执行。需要匹配的内核配置和 `Module.symvers`。以下命令会在单独目录生成 `local.ko`，不需要 root 权限，也不会加载模块。

```bash
(
    set -eu
    test -s "$KDIR/Makefile"
    test -s "$KDIR/Module.symvers"
    test "$(cat "$KDIR/include/config/kernel.release")" = "$TARGET"
    build=$(mktemp -d /var/tmp/fremont-build.XXXXXXXX)
    cp src/Makefile src/cros-ec-cec.c src/fremont.h "$build/"
    make -C "$KDIR" M="$build" CC=gcc W=1 -j3 modules
    strip --strip-debug "$build/cros-ec-cec.ko" -o "$build/local.ko"
    test "$(modinfo -F vermagic "$build/local.ko" | cut -d' ' -f1)" = "$TARGET"
    modinfo -F vermagic "$build/local.ko"
    sha256sum "$build/local.ko"
)
```

最后一行会打印校验值和产物的完整路径。更换目标时，重新设置两个变量，使用新目录编译。遇到 CEC 接口变化、缺少符号或内核版本不符时，请先针对目标源码进行适配。详见 [Linux 外部模块构建说明](https://docs.kernel.org/kbuild/modules.html)。

**4. 部署前重新验证。** 在目标机器比较 `modinfo -F vermagic /path/to/local.ko` 和 `modinfo -F vermagic cros_ec_cec` 的完整输出，并检查符号版本、依赖项和目标内核的验签策略。在匹配目标内核的隔离环境验证设备绑定、发送恢复和官方驱动回退。请勿直接替换 `install.sh` 的内嵌模块或放宽校验。

| 已用于构建的 Valve 内核头文件版本 | 结果 |
| --- | --- |
| `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` | 编译通过。发布的预编译文件也已通过 QEMU 测试。 |
| `7.3.5-valve1-1-neptune-73-gb34e3e1d99a9` | 仅通过编译和版本信息检查。 |
| `7.3.9-valve1-1-neptune-73-gfffd8382c37b` | 仅通过编译和版本信息检查。 |

以上编译使用 GCC 16.1.1、GNU binutils 2.46 和 pahole 1.31。两套 7.3 内核配置记录的是 GCC 16.2.1 和 pahole 1.32，工具版本有差异。两者只做了编译检查，本次 Release 没有提供或承诺支持 7.3 模块。编译工具及路径变化可能影响构建标识和校验值。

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

另用真实 systemd 和模拟 EC 测试了试用、未确认回滚、确认、启动参数跳过、手动回滚、卸载及探测失败回退。纯命令方式也在隔离的目标内核上验证。桌面入口测试使用模拟权限提示，未运行完整 SteamOS 桌面。

## 源码与验证

[驱动源码](src/cros-ec-cec.c) 基于 [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c)。恢复逻辑见 [fremont.h](src/fremont.h)。源码保留原作者和版权声明，修改部分使用 [GPL-2.0-or-later](COPYING) 许可证。

如需从已验证的模块和模板重新打包离线安装器，请执行 `python3 -B installer/build.py`。以下命令只验证发布文件，不会安装模块。安装测试需要普通用户、Bash、Python 3 和 kmod，桌面测试还需 PyGObject。

```bash
sha256sum -c SHA256SUMS
python3 -B installer/build.py --check
python3 -B tests/installer-test.py
python3 -B tests/desktop-test.py
```
