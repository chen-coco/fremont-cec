# Fremont HDMI-CEC

**English** · [简体中文](README.zh-CN.md)

An experimental Linux driver for the Valve Steam Machine (Fremont). It helps the next HDMI-CEC command get through after the embedded controller (EC) stops reporting transmit results. The original timeout remains visible.

**[Desktop ZIP](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/Fremont-CEC-3.9.10-v1.1.0.zip)** · [Offline installer](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/install.sh) · [Module only](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/cros-ec-cec.ko) · [Release notes](https://github.com/chen-coco/fremont-cec/releases/tag/v1.1.0) · [Source](src/) · [License](COPYING)

[Desktop and script installation](#install) · [Manual commands](#manual) · [Rebuild for a different kernel](#rebuild)

> [!WARNING]
> This unsigned third-party module was tested in QEMU with an emulated EC. No physical Steam Machine has been verified. Keep the stock module and existing security policies. Never force a module to load. The prebuilt binary targets **one exact kernel** listed below.

## Compatibility and checksums

| Item | Target for this binary |
| --- | --- |
| Device | Valve Fremont, x86-64, one CEC port |
| SteamOS build | 3.9.10 |
| Exact kernel release | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| Module | `cros_ec_cec` · `1.1.0-fremont` · 60,688 bytes |
| Stock `cros-ec-cec.ko.zst` SHA-256 | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |

The downloaded **uncompressed** module must have this SHA-256.

```text
c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af
```

Run `sha256sum -c SHA256SUMS` inside the full repository or extracted desktop bundle to verify scripts, module, sources and documentation. The separate `SHA256SUMS.txt` on the Release page covers the downloadable assets. Checksums verify file consistency. This release is unsigned.

<a id="install"></a>

## Install with automatic rollback

Use Desktop Mode on Valve Fremont. The installer needs a working `sudo` password. No network access, compilation or change to SteamOS read-only protection is required. If an older package is installed, run `sudo bash /var/lib/fremont-cec/manage uninstall` using its own manager, reboot and verify that the stock driver binds before installing this version.

### Option A · Desktop shortcuts

1. Download the **Desktop ZIP** above and extract it completely. Keep the directory structure. Open the `desktop/` folder in Dolphin.
2. Launch **1-Install.desktop** and authenticate when prompted. Save your work and reboot normally. The first boot is a trial.
3. Open **2-Status.desktop**. Check for `1.1.0-fremont` and a bound CEC device. Test volume tap, hold and release, input switching, audio and resume.
4. **Reboot without confirming to return to the stock driver.** Only choose **3-Confirm.desktop** if the trial worked and you want to enable it on subsequent boots.

**4-Rollback.desktop** disables the patch and keeps the files. **5-Uninstall.desktop** removes them. Reboot after either operation. If the desktop does not offer to run the shortcuts, use the terminal option below.

### Option B · Single offline script

Download [install.sh](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/install.sh) into its own directory, or use the file in the extracted ZIP. Run these commands in that directory. A failed checksum or compatibility check stops the chain.

```bash
echo '36e968c38f7e55307e9c7fa4de9f91f337a306848cccc1b7ea24dc40b2bc6ad8  install.sh' | sha256sum -c - &&
sudo bash ./install.sh check &&
sudo bash ./install.sh install
```

The script schedules one trial. It leaves the running desktop alone and never reboots automatically. **Reboot once**, then check the actual driver and binding.

```bash
sudo bash /var/lib/fremont-cec/manage status
```

During a trial you should see `Current driver  1.1.0-fremont`, `CEC device bound` and `Next boot  stock driver`. If CEC works, run the following command to keep it. Otherwise leave it unconfirmed and reboot.

```bash
sudo bash /var/lib/fremont-cec/manage confirm
```

The installer follows the system language. Add `--lang en` or `--lang zh-CN` to any action. Help needs no administrator privileges.

```bash
bash ./install.sh --lang zh-CN --help
bash ./install.sh --lang en --help
```

### Roll back, uninstall or retry

| Goal | Command after installation | Effect |
| --- | --- | --- |
| Roll back | `sudo bash /var/lib/fremont-cec/manage rollback` | Disable the service and keep files. Reboot to stock. |
| Uninstall | `sudo bash /var/lib/fremont-cec/manage uninstall` | Remove package files and service. Reboot to stock. |
| Try again | `sudo bash /var/lib/fremont-cec/manage trial` | Schedule another one-boot test. |

The ZIP also provides `sudo bash ./rollback.sh` and `sudo bash ./uninstall.sh`. Choose one. Neither action removes a live module mid-session.

The [boot service](installer/fremont-cec.service) runs before user sessions open. The [manager](installer/manage.sh) consumes the boot request **before** switching drivers. A failed compatibility check leaves the stock driver alone. A failed insertion or binding triggers an attempt to restore it immediately. Only a successful persistent boot re-arms itself. Check picture, sound and remote control behavior yourself after the service verifies loading and binding.

The package stores files in `/var/lib/fremont-cec/`, a unit and its enablement link under `/etc/systemd/system/`, and a runtime lock under `/run/`. It leaves the stock module, firmware and initramfs untouched. After a system update, check status again. A changed kernel or stock driver requires fresh validation.

If available, append `fremont_cec.disable=1` to the boot command line for **one boot**. This skips the service without clearing a confirmed setting. Run rollback or uninstall to keep it disabled. To inspect a failed boot, change `-b` to `-b -1` for the preceding boot, if its journal is available.

```bash
sudo journalctl -b -u fremont-cec.service --no-pager
sudo journalctl -b -k --no-pager | grep -Ei 'fremont-cec|cros.ec.cec|error writing CEC'
```

<a id="manual"></a>

## Manual installation for this boot only

For an experienced user who wants to run [kmod commands](https://man7.org/linux/man-pages/man8/insmod.8.html) directly. You need only [cros-ec-cec.ko](https://github.com/chen-coco/fremont-cec/releases/download/v1.1.0/cros-ec-cec.ko). These commands do not run an installer, create a startup service or replace any files under `/usr`. Use the managed trial above for persistent operation.

Start on the stock driver in a maintenance session with no active CEC clients and no managed trial or persistent mode scheduled. A live switch interrupts CEC. Do not proceed if the device is busy or your kernel disallows unsigned modules. Leave [signature enforcement](https://docs.kernel.org/admin-guide/module-signing.html), lockdown and LoadPin settings intact.

**1. Inspect the device and files.** Open Bash in the directory containing the module. Compare the values with the compatibility table. Both vermagic lines must match and the last line (reference count) must be `0`.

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

**2. Switch for this boot.** Paste the following block together. The checks must all pass before the stock module can be removed. If insertion fails, the last line tries to reload the stock module. Never use `--force`.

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

**3. Verify binding.** Insertion can succeed even if the driver does not bind. Look for `1.1.0-fremont`, a CEC device such as `/dev/cec0`, and a link to `/sys/module/cros_ec_cec`. A checksum marked OK on its own is insufficient.

```bash
cat /sys/module/cros_ec_cec/version
ls -l /dev/cec*
readlink -f /sys/bus/cec/devices/cec*/../driver/module
```

**4. Restore the stock driver.** Reboot normally, or, if the device is idle and the patch loaded, run the following. Check for stock source version `BB4E55917AAF56D16A06438` and a CEC device. If no driver is loaded, run `sudo modprobe cros_ec_cec`. If the device is busy or missing, reboot instead of forcing removal.

```bash
sudo rmmod cros_ec_cec && sudo modprobe cros_ec_cec
cat /sys/module/cros_ec_cec/srcversion
ls -l /dev/cec*
```

<a id="rebuild"></a>

## Rebuild for a different kernel

The release installer pins the exact kernel, stock module and embedded binary. A local build does not change those checks. Keep the new stock driver active while validating a port. First check whether Valve has already fixed the issue.

**1. Identify the target.** On the target Steam Machine, record the complete release string and the package that owns the stock module. The first three version numbers alone are insufficient.

```bash
TARGET=$(uname -r)
KDIR="/usr/lib/modules/$TARGET/build"
printf '%s\n' "$TARGET" "$KDIR"
pacman -Qo "$(modinfo -n cros_ec_cec)"
```

**2. Prepare matching headers.** On a Linux x86-64 build machine, use the complete `TARGET` string from step 1. If the matching prepared `KDIR` already exists, skip extraction. Otherwise get the exact `linux-neptune-XX-headers` package for the installed kernel package **and revision** from the corresponding Valve repository, such as [3.9](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/) or [3.10](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.10/os/x86_64/). Verify its signature with the trusted distribution keyring before use. The [3.9.10 example](https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst) only fits the listed 7.2.15 build.

Set `ARCHIVE` to the local filename with its full path. Extract it as a regular user without changing the system image. For example, use `ARCHIVE="$HOME/Downloads/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst"` for the 3.9.10 example.

```bash
headers=$(mktemp -d /var/tmp/fremont-headers.XXXXXXXX)
tar --zstd -xf "$ARCHIVE" -C "$headers"
KDIR="$headers/usr/lib/modules/$TARGET/build"
```

Check the kernel configuration against the local tools. Install matching GCC, make, binutils, kmod, libelf, zstd, pahole and any required development libraries in your build environment. A stock SteamOS installation may lack these tools.

```bash
cat "$KDIR/include/config/kernel.release"
grep -E '^CONFIG_(CC_VERSION_TEXT|PAHOLE_VERSION)=' "$KDIR/.config"
gcc --version | head -n 1
pahole --version
```

**3. Build in a fresh directory.** Use Bash from the full repository root, retaining `KDIR` and `TARGET`. The commands require the matching kernel configuration and `Module.symvers`. They create a new `local.ko` in the printed directory without root privileges or any attempt to load it.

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

The last line prints the checksum and absolute output path. For another target, set both variables again and build in a fresh directory. If there are CEC API errors, missing symbols or a release mismatch, stop and adapt the code against the target tree. See [Linux external module builds](https://docs.kernel.org/kbuild/modules.html).

**4. Validate before deployment.** Compare the full `modinfo -F vermagic /path/to/local.ko` with `modinfo -F vermagic cros_ec_cec` on the target. Check symbol versions, dependencies and the target kernel's signature policy. Test binding, transmit recovery and restoration of the stock driver on an isolated matching kernel. Do not replace the binary inside `install.sh` or relax its checks.

| Valve kernel release used for headers | Result |
| --- | --- |
| `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` | Built. The published binary also passed the QEMU tests. |
| `7.3.5-valve1-1-neptune-73-gb34e3e1d99a9` | Compiled and checked release metadata only. |
| `7.3.9-valve1-1-neptune-73-gfffd8382c37b` | Compiled and checked release metadata only. |

The build checks used GCC 16.1.1, GNU binutils 2.46 and pahole 1.31. Both 7.3 header configurations list GCC 16.2.1 and pahole 1.32. Their builds are compile checks only. No 7.3 module is included or supported in this release. Tool versions and source paths can affect the build ID and checksum.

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

Separate tests used systemd and a simulated EC to exercise the trial, automatic and manual rollback, confirmation, a one-boot skip, uninstall and failed-probe recovery. The manual commands also ran in an isolated guest on the target kernel. Desktop entry tests used a mock privilege prompt without a full SteamOS desktop.

## Source and checks

The [driver](src/cros-ec-cec.c) is based on [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c). See [fremont.h](src/fremont.h) for recovery logic. The original author and copyright notices are preserved. Modifications are distributed under [GPL-2.0-or-later](COPYING).

To recreate the offline installer from the verified binary and templates, use `python3 -B installer/build.py`. The following checks run without installing the module. The installer tests use an unprivileged account, Bash, Python 3 and kmod. Desktop checks also need PyGObject.

```bash
sha256sum -c SHA256SUMS
python3 -B installer/build.py --check
python3 -B tests/installer-test.py
python3 -B tests/desktop-test.py
```
