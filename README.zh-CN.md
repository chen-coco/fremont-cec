# Fremont HDMI-CEC v1.3.0

[English](README.md) · **简体中文**

给 **Valve Steam Machine（Fremont）** 的 HDMI-CEC 兼容性补丁。适用于开机后电视遥控器无法操作 Steam、机器控制音响失败，或接入机器后电视与 ARC 音响的联动中断等情况。请先核对下方机型和内核。

**[下载桌面安装包](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-3.9.10-v1.3.0.zip)** · [单文件离线安装器](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/install.sh) · [附件校验值](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/SHA256SUMS.txt) · [发布说明](https://github.com/chen-coco/fremont-cec/releases/tag/v1.3.0)

[从旧版本升级](#upgrade) · [安装与回退](#install) · [实机对照](#results) · [诊断](#diagnostics) · [只加载驱动](#manual) · [驱动编译](#rebuild) · [用户态源码与构建](userspace/README.md)

> [!WARNING]
> 第三方实验版本，包含未签名的内核模块。请保留系统安全设置，勿强制加载。首次安装只试用一次，未确认时下次重启恢复原厂组件。**实测组合的 CEC 持续无响应时，请[重启电视并重新连接 HDMI ARC](#arc-recovery)。**

## 本版改了什么

| 组件 | 改动 |
| --- | --- |
| [内核驱动 pa3](src/fremont.h) | 单端口 Fremont 与 AMD 显卡共用 HDMI 物理地址通知。保护申请逻辑地址时的自轮询，限制短查询的等待时间和连续故障后的发送频率。 |
| [cecd](userspace/fremont.rs) | 保留 CEC 1.4，取消注册时的厂商 ID 广播。启动时等 12 秒，重新连接后等 5 秒再申请地址。延后并合并重复的信号源回复，取消启动时主动查询当前信号源的广播。 |
| [音量控制](userspace/audio.rs)和[会话服务](userspace/session.py) | 检查音响的实际应答，限制故障重试次数。链路异常时可在 HDMI 空闲时临时改用本机音量，音响应答后按原设置接回。保留已保存的偏好和用户手动调节。 |

CEC 1.4 是控制协议版本。补丁不更改 HDMI 视频模式、带宽、分辨率、刷新率或音频格式。**单独安装 `.ko` 只会得到驱动部分。** 要安装全部组件，请用桌面包或单文件安装器。

## 兼容范围

| 项目 | 发布版目标 |
| --- | --- |
| 设备 | Valve Fremont，x86-64，单 CEC 端口 |
| SteamOS | 3.9.10，实测系统构建 `20261217.1` |
| 完整内核 | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| 驱动 | `1.1.0-fremont-pa3`，`srcversion F19BFA18AF920701380A105` |
| 用户服务 | 基于 Valve `cecd 0.3.0-2`（参数 `-e`）及 `cec-audio-control 0.1.0-7`，另含会话辅助程序 |

`v1.3.0` 是组合包版本。安装器核对机型、内核、原厂驱动、CEC 程序、用户服务及音量套接字的配置文件。系统升级后如校验不通过，请保留新版原厂组件。

<a id="upgrade"></a>

## 从旧版本升级

首次安装可直接跳到[安装与回退](#install)。升级前请保留旧安装包，按**原来的安装方式**处理。若当时同时改了驱动和 `cecd`，两项都要检查。

**1. 停用并移除旧版本。**

| 原来的安装方式 | 升级前的操作 |
| --- | --- |
| 桌面安装包或离线脚本 | 用**旧包**的 `desktop/5-Uninstall.desktop` 或 `uninstall.sh`（如有）。已安装管理器的用户也可直接执行下方卸载命令。选择一种即可。 |
| 只用 `insmod` 临时加载过 `.ko` | 如果没有设置开机加载，保存工作后直接重启即可。无需在使用中卸载模块。 |
| 手动配置了开机加载或替换过系统模块 | 按原安装说明撤销自定义加载项并恢复原厂文件。不要让两套加载方式同时生效。 |
| 单独改过 `cecd` 或添加过辅助服务 | 用 `systemctl --user cat cecd.service` 找出旧补丁的覆盖项。按原说明备份并撤销这些项及旧辅助服务，保留其他个人设置。 |

如原版本提供了 `/var/lib/fremont-cec/manage`，可用它卸载。**仅执行 `rollback` 会保留文件，不能替代卸载。** 若无此管理器，请按上表处理，不要用新版卸载器强行清理旧目录。

```bash
sudo bash /var/lib/fremont-cec/manage uninstall
```

**2. 正常重启，确认原厂组件已恢复。** 在目标系统的桌面终端执行以下只读检查。

```bash
cat /sys/module/cros_ec_cec/srcversion
ls -l /dev/cec*
systemctl --user show cecd.service -p ExecStart -p DropInPaths
```

本页所列内核的原厂驱动应显示 `BB4E55917AAF56D16A06438`，并存在 CEC 设备。`ExecStart` 应指向 `/usr/bin/cecd -e`，`DropInPaths` 中应没有旧补丁。若仍加载旧文件，请先检查旧安装方式。

**3. 安装新版并再次重启。** 按[下方步骤](#install)校验并安装桌面包或单文件脚本。重启后检查状态，验证遥控器方向键、音响和机器音量，再确认长期启用。试用失败时再次重启会回到原厂。若要换回旧版，请先卸载本版并重启，再用保留的旧包安装。

<a id="install"></a>

## 安装与回退

### 开始前

- 在桌面模式操作，准备 SteamOS 账户的 `sudo` 密码。确认电视和 Steam 的 HDMI-CEC 开关已开启。安装全程可离线，无需关闭系统只读保护。
- 已安装旧补丁的用户请先完成[旧版本清理和重启检查](#upgrade)。安装器会拒绝覆盖已有的其他版本。
- 下载 [SHA256SUMS.txt](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/SHA256SUMS.txt) 到附件同一目录，运行 `sha256sum --ignore-missing -c SHA256SUMS.txt`。确认实际下载的文件名显示 `OK`。解压后还可在包内执行 `sha256sum -c SHA256SUMS`。哈希用于核对文件内容，发布包没有数字签名。

### 方式一 · 桌面安装包

1. 下载 [Fremont-CEC-3.9.10-v1.3.0.zip](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-3.9.10-v1.3.0.zip)，完整解压后在 Dolphin 中打开 `desktop/`。保留目录结构，勿在压缩包里直接运行。
2. 运行 **1-Install.desktop**，按提示输入密码。保存工作，正常重启。
3. 登录后等待 30–60 秒，再运行 **2-Status.desktop**。应看到 `1.1.0-fremont-pa3`、CEC 设备已绑定以及“本包 cecd 运行中”。试用期间显示“下次启动 原厂驱动和 cecd”是正常的。
4. 用电视遥控器移动 Steam 菜单，检查松开后能停下。再分别用电视遥控器和机器调音量，确认音响有声。日常使用睡眠的用户也请测试唤醒。
5. **都正常后**运行 **3-Confirm.desktop** 长期启用。若菜单和音量持续无响应，先按[电视和 ARC 恢复步骤](#arc-recovery)处理。若决定回退，试用期间不确认并重启机器即可，也可以用 **4-Rollback.desktop** 回滚或 **5-Uninstall.desktop** 卸载，再重启机器。

若桌面阻止启动快捷方式，在已校验的解压目录用下面的命令即可。

### 方式二 · 单文件离线安装器

单独下载 [install.sh](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/install.sh) 并核对校验值。先检查兼容性，再安装。

```bash
sudo bash ./install.sh --lang zh-CN check
sudo bash ./install.sh --lang zh-CN install
```

正常重启，查看本次和下次开机状态。

```bash
sudo bash /var/lib/fremont-cec/manage --lang zh-CN status
```

按桌面方式第 4 步实测声音、音量和菜单。确认时会检查驱动绑定、用户服务及链路状态。链路状态不可读或仍处于故障时，无法确认。确认后下次启动显示“校验后启用补丁”。

```bash
sudo bash /var/lib/fremont-cec/manage --lang zh-CN confirm
```

安装器会跟随系统语言，也接受 `--lang en` 和 `--lang zh-CN`。`bash ./install.sh --help` 和 `bash ./install.sh licenses` 无需提权。

| 操作 | 命令 | 重启后 |
| --- | --- | --- |
| 回滚 | `sudo bash /var/lib/fremont-cec/manage rollback` | 使用原厂组件，保留本包文件 |
| 卸载 | `sudo bash /var/lib/fremont-cec/manage uninstall` | 使用原厂组件，移除本包文件和服务 |
| 重新试用 | `sudo bash /var/lib/fremont-cec/manage trial` | 保留安装文件时，可再次试用一轮 |

完整包也提供 `sudo bash ./rollback.sh` 和 `sudo bash ./uninstall.sh`。这些操作保留当前会话，重启后才切换。若可临时修改内核启动参数，添加 `fremont_cec.disable=1` 能跳过一次补丁，已安排的启动状态会保留。

### 启动时具体做了什么

[开机服务](installer/fremont-cec.service)在登录前执行[管理器](installer/manage.sh)，先消费本次启动请求，原厂驱动正被占用时跳过切换。pa3 绑定且能读取链路状态后，管理器在 `/run/fremont-cec/` 放置程序，在 `/run/systemd/user/` 创建临时服务配置，启动会话辅助程序、指定 CEC 和音量程序，并让 SteamOS 管理器在 `cecd` 之后启动。

安装文件位于 `/var/lib/fremont-cec/`，服务和启用链接位于 `/etc/systemd/system/`。`/run` 中的程序与覆盖项随重启清除。加载、绑定或运行时配置失败时会尝试恢复原驱动。长期模式只在本次部署成功后才安排下一次。安装器保留 `/usr`、固件、initramfs、用户目录和 Steam 偏好。

<a id="results"></a>

## 实机对照与局限

以下是早期精简版的对照测试。设备为同一台 Fremont、海信电视 HDMI 1 和小米 Sound 2 Max 无线连接器（ARC），每行对应一次启动。

| 组合 | 实际观察 |
| --- | --- |
| pa3 + 精简版 | 保持接线重启。物理地址 `1.0.0.0`，机器逻辑地址 4，音响地址 5。内核发送超时 0 次。遥控器可移动 Steam 菜单、调音响，机器调音量实测 `29 → 25 → 29`。 |
| 原厂驱动 + 同一精简版 | 物理地址正确，随后丢失逻辑地址。轮询电视超时 1 次，地址自轮询超时 14 次，EC 忙 5 次。未发现音响。 |
| 换回 pa3 + 精简版 | 开始两次地址申请仍失败，驱动提前中止并恢复本机端口。期间重接了小米连接器的 ARC 线，本机也释放端口并重启了 `cecd`，之后刷新了运行时音量绑定。菜单和音量恢复，机器实测 `41 → 37 → 41`。 |

精简版后来仍在开机后回复设备名和发送静音键时超时。加上延迟回复后，两次信号源回复均发送成功，用户确认声音、菜单和音量都正常。期间还重启了电视并调整了 ARC 连接，无法单独判断软件的作用。

实机测试使用用户目录的服务覆盖。发布版还取消了测试中超时的额外启动查询 `4F 85`。安装与回退流程已在隔离环境测试。最终安装包的整机重启和多次隔夜开机仍待验证。

<a id="diagnostics"></a>

## 怎么判断是否生效

```bash
sudo bash /var/lib/fremont-cec/manage status
systemctl --user show cecd.service -p ActiveState -p DropInPaths -p ExecStart
cat /sys/bus/cec/devices/cec*/../fremont_link
sudo journalctl -b -u fremont-cec.service --no-pager
sudo journalctl -b -k --no-pager | grep -Ei 'fremont-cec|cros.ec.cec|error writing CEC'
```

- `fremont_link` 是只读快照。第一列是驱动记录的故障次数，第二列是最近观察的链路状态。`0` 尚未验证，`1` 遇到故障，`2` 收到对端消息，`3` 发往电视或音响的定向消息得到确认，`4` 随后收到有效音量报告。状态可能保留，最终请以实际按键和声音为准。
- `pa3` 对卡住的地址自轮询设置约 520 毫秒保护。连续故障时发送暂停窗口从 10 秒增至 60 秒，收到相关对端消息可提前结束等待。不会伪造地址空闲回应或重放已接受的按键。普通按键和长消息保留内核等待时间。
- 看到“已配置”但未显示“运行中”，请查看上面的 `DropInPaths`、Steam 的 CEC 开关及 `journalctl --user -b -u cecd.service`。上次启动的日志可用 `-b -1` 查看。

<a id="arc-recovery"></a>

### HDMI-CEC 持续无响应时怎么恢复

在实测的海信电视和小米 Sound 2 Max 无线连接器上，电视遥控器有时既不能操作 Steam 菜单，也不能调音响音量，即使声音还在。此时 CEC 持续超时，**重启 Steam Machine 或反复重启 `cecd`、音量服务都没用。要重启电视，并重新建立 HDMI ARC 连接。**

1. 保存上面的日志，停止反复探测。保持 Steam Machine 开机，连接机器的 HDMI 线不动。
2. 在电视系统菜单选择「重启」。等电视开机后，只拔下音响接在电视 ARC/eARC 口的 HDMI 线，等约 10 秒再插回原口。
3. 切回 Steam 所在的输入，等 30–60 秒。分别确认 Steam 有声、电视遥控能调音响音量、方向键能移动 Steam 菜单。

只有一次超时且操控正常时，无需执行这套操作。若试用后决定回退，仍需按[回退步骤](#install)重启机器以切换软件版本。

<a id="manual"></a>

## 进阶操作 · 仅在本次启动加载驱动

此操作仅加载 [pa3 模块](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/cros-ec-cec.ko)，不会修改 `cecd` 或启用 CEC 1.4 配置。只想试用完整组合时，请使用[上面的安装器](#install)。

请从官方驱动开始，在没有 CEC 客户端占用的维护环境中操作，确保没有已安排的试用或长期启用状态。切换过程中 CEC 会暂时中断。设备正忙或内核不允许未签名模块时，请停止操作。保留现有[模块验签](https://docs.kernel.org/admin-guide/module-signing.html)、内核锁定和 LoadPin 策略。

**1. 核对设备和文件。** 在模块所在目录打开 Bash，对照兼容范围和文末的校验表检查输出。两行 vermagic 必须相同，最后一行的模块引用计数必须为 `0`。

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
echo '07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6  cros-ec-cec.ko' | sha256sum -c - &&
sudo rmmod cros_ec_cec &&
{ sudo insmod ./cros-ec-cec.ko || sudo modprobe cros_ec_cec; }
```

**3. 确认绑定。** 加载命令成功后，仍需确认驱动绑定到了设备。应同时看到 `1.1.0-fremont-pa3`、类似 `/dev/cec0` 的 CEC 设备和指向 `/sys/module/cros_ec_cec` 的路径。仅看到文件校验通过还不够。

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

**2. 准备完全匹配的头文件。** 在 x86-64 Linux 构建环境中，将 `TARGET` 设置为第一步记录的完整字符串。如果已有对应的 `KDIR` 构建目录，可以跳过解压。否则，从相应的 Valve 仓库（如 [3.9](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/) 或 [3.10](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.10/os/x86_64/)）取得与内核软件包**版本和修订号**一致的 `linux-neptune-XX-headers`，先用可信的发行版密钥环验证软件包签名。[3.9.10 头文件示例](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst) 只适合兼容范围和校验表对应的 7.2.15 内核。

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

## 校验值、源码和测试

| 文件 | SHA-256 |
| --- | --- |
| [cros-ec-cec.ko](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/cros-ec-cec.ko) | `07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6` |
| [cecd](userspace/cecd.xz) 解压后 | `a32125514f3ca664f67456f91c1b7847d31ae7519ea2fe87646e8469fa6f104d` |
| [cec-audio-control](userspace/cec-audio-control.xz) 解压后 | `ecb0bfcb1c898bbdc6034e40e04c5eea85088df9d6e02e156e26a953c755cb7f` |
| 原厂 `cros-ec-cec.ko.zst` | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |
| 原厂 `/usr/bin/cecd` | `637bf27d4167c540a79fde615faa9cc837bda97fc4cb1440b74ba1e48ae6ac9d` |
| 原厂 `/usr/bin/cec-audio-control` | `03cdc0c717b40c313eada7534c0657c7645038e28999f63d40edb67204a4c7e9` |

[驱动源码](src/cros-ec-cec.c) 基于 [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c)，沿用 [GPL-2.0-or-later](COPYING)。[离线用户态源码包](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-userspace-source-v1.3.0.zip) 含 Valve 源码、补丁、锁定依赖、[重建脚本](userspace/rebuild.py) 和[许可声明](userspace/THIRD-PARTY.txt)。CEC 补丁沿用 [LGPL-2.1-or-later](userspace/COPYING.LESSER)，音量程序的修改沿用 [MIT](userspace/COPYING.MIT)。

实测程序构建时通过 `linux-cec` 1,124 项、`cecd` 96 项和音量服务 3 项测试。以下检查使用普通 Linux 用户、Bash、Python 3.13 以上版本、C 编译器、kmod、xz 和 PyGObject。驱动测试模拟 EC，安装器测试在临时目录模拟驱动和 systemd，桌面检查模拟提权。重新生成离线安装器可执行 `python3 -B installer/build.py`。

```bash
sha256sum -c SHA256SUMS
python3 -B installer/build.py --check
testdir=$(mktemp -d)
cc -std=gnu11 -I src tests/test-guard.c -o "$testdir/test-guard" && "$testdir/test-guard"
python3 -I -B userspace/test_session.py
python3 -B tests/installer-test.py
python3 -B tests/desktop-test.py
```

如需重新生成发布附件，请解压专用源码包，将下方的 `/path/to/sources` 换成其中的 `sources/` 路径。使用新的输出目录。[打包脚本](installer/package.py) 在本地校验所有输入和两个 ZIP 的内容。

```bash
python3 -B installer/package.py /path/to/sources ./release-output
```
