# Fremont HDMI-CEC

**English** · [简体中文](README.zh-CN.md)

An experimental Linux driver for the Valve Steam Machine (Fremont). It helps the next HDMI-CEC command get through after the embedded controller (EC) stops reporting transmit results. The original timeout remains visible.

**[Download cros-ec-cec.ko](https://raw.githubusercontent.com/chen-coco/fremont-cec/main/cros-ec-cec.ko)** · [Checksums](SHA256SUMS) · [Source](src/) · [License](COPYING)

> [!WARNING]
> This is an unsigned third-party kernel module. Testing used QEMU and emulated EC hardware. Physical hardware remains unverified. This standalone file includes no installer or automatic rollback. Keep the stock driver and your existing security settings. Do not force-load the module.

## Check compatibility

| Item | Target for this binary |
| --- | --- |
| Device | Valve Fremont, x86-64, one CEC port |
| SteamOS build | 3.9.10 |
| Exact kernel release | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| Module | `cros_ec_cec` · `1.1.0-fremont` · 60,688 bytes |
| Stock `cros-ec-cec.ko.zst` SHA-256 | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |

Run these read-only checks in the download directory. They do not install or load the module.

```bash
cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name
uname -m
uname -r
modinfo -F version ./cros-ec-cec.ko
modinfo -F vermagic ./cros-ec-cec.ko
sha256sum ./cros-ec-cec.ko
sha256sum "$(modinfo -n cros_ec_cec)"
```

The downloaded **uncompressed** module must have this SHA-256.

```text
c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af
```

With a full checkout, run `sha256sum -c SHA256SUMS` to check the module, sources and license. If SteamOS changes the kernel release or the stock driver, keep the updated stock driver. This binary has no automatic rebuild mechanism.

## What recovery does

- After a transmit timeout or repeated BUSY responses, the driver can cycle the CEC port and restore its logical address before the next write. It limits how often this can happen.
- A timed-out volume key press may already have reached the receiver. The driver avoids replaying that press and lets a separate release command through.
- Address allocation needs an explicit NACK. A timeout alone never establishes that an address is free.

In one injected failure, `40 71` timed out with TX status `A0`. The next two commands, `40 04` and `4F 82 40 00`, both returned TX status `01`. A successful transmission alone cannot establish that a TV responded or that audio resumed.

| Kernel log fragment | Meaning |
| --- | --- |
| `recovery cause=timeout` | The previous transmit result was missing. |
| `cause=busy` or `cause=claim` | Recovery followed repeated BUSY responses or an address self-poll problem. |
| `off=0 on=0 restore=0` | The requested operations returned success. When `mask=0000`, there was no address to restore. Check the next real command. |
| `restore failed` | Transmission is paused. Re-enable CEC or reboot with the stock driver. |

## Scope of testing

The target SteamOS kernel ran in QEMU with a simulated HDMI connection. The tests exercised both RO and RW routines from EC F01070 (F7F0108) with injected controller events. Each region ran 58 scenarios covering 255 steps. At each of the 123 transmit positions, a separate run withheld completion and verified one successful follow-up. The kernel fault-injection suite passed 86 assertions.

The driver leaves EC firmware unchanged. A port cycle can discard unread messages. A sufficiently late notification may still be ambiguous. The tests do not establish real-world ARC/eARC audio stability.

## Source and build

The [driver](src/cros-ec-cec.c) is based on [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c). See [fremont.h](src/fremont.h) for recovery logic. The original author and copyright notices are preserved. Modifications are distributed under [GPL-2.0-or-later](COPYING).

For a local build, set `KDIR` to the matching prepared kernel build directory with `Module.symvers`. The reference tools were GCC 16.1.1, GNU binutils 2.46 and pahole 1.31. Run from the repository root as an ordinary user. The output stays in `src/` and the published binary remains untouched.

```bash
make -C "${KDIR:?Set KDIR}" M="$PWD/src" CC=gcc W=1 -j3 modules
strip --strip-debug src/cros-ec-cec.ko -o src/local.ko
modinfo -F vermagic src/local.ko
```

Tool versions and build paths can change the build ID. The published checksum identifies the supplied binary.
