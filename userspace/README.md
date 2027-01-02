# Fremont CEC v1.3.0 · User-space source / 用户态源码

[Offline source ZIP / 离线源码包](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-userspace-source-v1.3.0.zip) · [Dependency notices / 依赖声明](THIRD-PARTY.txt)

| Component / 组件 | Changes / 改动 |
| --- | --- |
| [Valve cecd 0.3.0-2](https://gitlab.steamos.cloud/holo/linux-cec) | [Registration](device.patch), [CEC 1.4 and menu handling](compat.patch), [routing](routing.patch), [timers and tests](fremont.rs) · 地址申请、CEC 1.4、菜单与信号源回复 |
| [Valve cec-audio-control 0.1.0-7](https://gitlab.steamos.cloud/holo/cec-audio-control) | [Audio route and response checks](audio.rs) · 音量通路与应答校验 |
| [Session helper](session.py) | [Bounded recovery and HDMI volume tests](test_session.py) · 有限重试、临时本机音量与恢复测试 |

The Git repository includes both unmodified upstream source trees in `sources/*.tar`. The **offline source ZIP** also contains the two SteamOS source packages with 154 and 145 locked crates. Extract that ZIP and run the commands below from the directory containing [rebuild.py](rebuild.py). It checks all four archives and each crate, applies the three patches in order, installs the two Rust source files into the build tree and removes the old periodic audio poll. No service is started or installed.

仓库中 `sources/*.tar` 是两份未修改的上游源码。**离线源码包**还包含两个 SteamOS 源码归档，分别带有 154 和 145 个锁定版本的依赖包。解压后，在 [rebuild.py](rebuild.py) 所在目录执行下方命令。脚本校验四个归档及各个依赖包，依次应用三份补丁，将两个 Rust 文件放入构建目录并移除原定时音量查询。构建过程不会安装或启动服务。

## Build and test / 构建与测试

Use a regular x86-64 Linux account with Python 3.12+, Git, Rust, Cargo, rustfmt, GCC, GNU binutils, pkg-config and the development headers for libudev. The build used Rust 1.97.1, GCC 16.1.1 and the BFD linker. Toolchain differences can change the binary hashes. Use a new output directory on each run.

请使用 x86-64 Linux 普通用户，准备 Python 3.12 以上版本、Git、Rust、Cargo、rustfmt、GCC、GNU binutils、pkg-config 和 libudev 开发头文件。发布时使用 Rust 1.97.1、GCC 16.1.1 和 BFD 链接器。工具链不同可能影响二进制校验值。每次执行请使用新的输出目录。

```bash
sha256sum -c SHA256SUMS
python3 -I -B test_session.py
tools=$(mktemp -d)
printf '%s\n' '#!/bin/bash' 'exec gcc "$@" -fuse-ld=bfd' > "$tools/x86_64-linux-gnu-gcc"
chmod 755 "$tools/x86_64-linux-gnu-gcc"
PATH="$tools:$PATH" python3 -I -B rebuild.py ./build
sha256sum ./build/target/release/cecd ./build/target/release/cec-audio-control
```

To inspect the patched sources without compiling, run `python3 -I -B rebuild.py --prepare-only ./verified`. The two trees are in `verified/src` and `verified/audio`.

只想查看合并补丁后的源码，可执行 `python3 -I -B rebuild.py --prepare-only ./verified`，两份源码位于 `verified/src` 和 `verified/audio`。

| Output / 输出 | SHA-256 |
| --- | --- |
| `cecd` | `a32125514f3ca664f67456f91c1b7847d31ae7519ea2fe87646e8469fa6f104d` |
| `cec-audio-control` | `ecb0bfcb1c898bbdc6034e40e04c5eea85088df9d6e02e156e26a953c755cb7f` |

CEC changes retain [LGPL-2.1-or-later](COPYING.LESSER), audio changes retain [MIT](COPYING.MIT) and the session and build scripts use GPL-2.0-or-later. The release archive includes the corresponding license texts.

CEC 修改沿用 [LGPL-2.1-or-later](COPYING.LESSER)，音量程序修改沿用 [MIT](COPYING.MIT)，会话及构建脚本使用 GPL-2.0-or-later。离线源码包包含相应许可证文本。
