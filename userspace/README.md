# CEC 1.4 playback profile · 精简版播放设备配置

[Offline source ZIP / 离线源码包](https://github.com/chen-coco/fremont-cec/releases/download/v1.2.0/Fremont-CEC-cecd-source-v1.2.0.zip) · [Valve linux-cec](https://gitlab.steamos.cloud/holo/linux-cec) · [Four-line patch / 四行改动](cec14-no-vendor.patch) · [License / 许可证](COPYING.LESSER) · [Dependency notices / 依赖声明](THIRD-PARTY.txt)

## English

Fremont CEC v1.2.0 uses the source for Valve's `cecd 0.3.0-2`, upstream revision `361be30d300c23d79cf0a74f3f02a6d94a2e6946`. When registering a single playback device, the patch sets CEC 1.4 and `CEC_VENDOR_ID_NONE` in `linux-cec/src/device.rs`. It leaves the device name, logical address selection, discovery, key handling and command line intact. `cecd --version` still reports `0.3.0`. The release ELF has SHA-256 `98f295ee6090a35c0d22741c2074554d8e2da07dc67cdd1d1c3b37584e7bf097`.

Extract the **offline source ZIP** and run the commands below next to `rebuild.py`. GitHub's automatic source archives contain the patch and build script. Only the dedicated ZIP includes the upstream tar and the 154 locked crate archives. Build as a regular x86-64 Linux user with Python 3.12+, Git, Rust, Cargo, a C linker and standard development headers. The release build used Rust 1.97.1 and GCC 16.1.1. Toolchains are separate. Each command needs a fresh output path.

## 简体中文

本版基于 Valve `cecd 0.3.0-2`。仅在注册单一播放设备时，将 `linux-cec/src/device.rs` 中的协议版本设为 CEC 1.4，厂商 ID 设为 `CEC_VENDOR_ID_NONE`。设备名、地址选择、设备发现、按键处理和启动参数保持原有逻辑。`cecd --version` 仍显示 `0.3.0`，请用上方 SHA-256 识别发布的程序。

请下载并解压上方**离线源码包**，在 `rebuild.py` 所在目录执行。GitHub 自动生成的源码归档含补丁和脚本，完整上游源码及 154 个依赖包在专用 ZIP 中。使用普通用户和 x86-64 Linux，准备 Python 3.12 以上版本、Git、Rust、Cargo、C 链接器及系统开发头文件。发布时使用 Rust 1.97.1 和 GCC 16.1.1，工具链需另备。每次执行都要用新的输出目录。

## Build · 构建

```bash
sha256sum -c SHA256SUMS
python3 -B rebuild.py --prepare-only ./verified
python3 -B rebuild.py ./build
sha256sum ./build/target/release/cecd
```

`--prepare-only` verifies both source archives and every packaged crate against `Cargo.lock`, then verifies that only the expected Rust file changed. The full build runs both test suites offline. It never starts a system service or installs a binary. Custom builds can differ from the released bytes.

`--prepare-only` 核验两个归档及 `Cargo.lock` 中的依赖，应用补丁后检查改动范围。完整构建还会离线运行两组测试，不会启动服务或安装程序。自行编译的文件哈希可能随工具链而变化。

| Input / 输入 | SHA-256 |
| --- | --- |
| `sources/cecd-src.tar` | `196b20a55dbcd3361ed67f92130058bd7a48d98e7a3dd3a50379e706f7e1e6ad` |
| `sources/cecd-0.3.0-2.src.tar.gz` | `17cbf7826e1596a5b68f7b6112cd08325455c91f5c81cea67d7c139f9f09d00f` |
| `cec14-no-vendor.patch` | `9e134c0addcbab7d867d469c20cd84b7a5ac20bf1ddf0e8cca6adc66776154dd` |

The change to Valve's library retains LGPL-2.1-or-later. Original notices and dependency licenses are included in the sources. The build helper is GPL-2.0-or-later.

对 Valve 库的改动沿用 LGPL-2.1-or-later。源码包保留上游声明及依赖许可证。构建脚本使用 GPL-2.0-or-later。
