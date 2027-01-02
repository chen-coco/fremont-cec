# Fremont HDMI-CEC v1.3.0

**English** · [简体中文](README.zh-CN.md)

An experimental HDMI-CEC compatibility package for the **Valve Steam Machine (Fremont)**. Try it if your TV remote stops moving the Steam menu after boot, Steam loses control of your sound system or connecting the machine disrupts TV-to-ARC volume control. Check the exact hardware and kernel first.

**[Download desktop ZIP](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-3.9.10-v1.3.0.zip)** · [Single offline installer](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/install.sh) · [Asset checksums](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/SHA256SUMS.txt) · [Release notes](https://github.com/chen-coco/fremont-cec/releases/tag/v1.3.0)

[Upgrade from an older version](#upgrade) · [Install and roll back](#install) · [Hardware comparison](#results) · [Diagnostics](#diagnostics) · [Driver only](#manual) · [Kernel build](#rebuild) · [User-space source and build](userspace/README.md)

> [!WARNING]
> Experimental third-party software with an unsigned kernel module. Keep existing security policies and never force a module to load. A trial lasts one boot unless you confirm it. **If CEC stays unresponsive on the tested setup, [restart the TV and reconnect HDMI ARC](#arc-recovery).**

## What changed

| Component | Behavior |
| --- | --- |
| [pa3 kernel driver](src/fremont.h) | On single-port Fremont hardware, the driver shares HDMI physical-address notifications with the AMD GPU. It guards address self-polls, limits waits for short queries and slows down transmission after repeated faults. |
| [cecd](userspace/fremont.rs) | Uses CEC 1.4 and skips the vendor ID broadcast. Waits 12 seconds at startup and 5 seconds after reconnect before claiming an address. Gives the TV time to select the input, combines duplicate Active Source replies and skips the automatic Request Active Source broadcast. |
| [Audio control](userspace/audio.rs) and [session service](userspace/session.py) | Checks for a real audio response and limits recovery attempts. Can temporarily switch idle HDMI to local volume and restore external volume when the sound system replies. Respects the saved setting and changes made by the user. |

CEC 1.4 describes the control protocol. The patch leaves HDMI video modes, bandwidth, resolution, refresh rate and audio formats alone. **The standalone `.ko` provides only the driver.** Use the desktop ZIP or offline script for all components.

## Compatibility

| Item | Release target |
| --- | --- |
| Hardware | Valve Fremont, x86-64, single CEC port |
| SteamOS | 3.9.10, tested on build `20261217.1` |
| Full kernel release | `7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2` |
| Driver | `1.1.0-fremont-pa3`, `srcversion F19BFA18AF920701380A105` |
| User services | Valve `cecd 0.3.0-2` with `-e`, `cec-audio-control 0.1.0-7`, session helper |

`v1.3.0` is the package version. The installer checks the hardware, kernel, stock driver, CEC binaries, user services and audio socket unit. If an update changes those files, keep the updated stock components until compatibility has been checked.

<a id="upgrade"></a>

## Upgrade from an older version

First installation? Go straight to [Installation and rollback](#install). Otherwise, keep the old package and follow the steps for **how you installed it**. Check both the driver and `cecd` if you customized both.

**1. Disable and remove the previous installation.**

| Previous installation | What to do before upgrading |
| --- | --- |
| Desktop ZIP or offline script | Use the **old package's** `desktop/5-Uninstall.desktop` or `uninstall.sh` if available. If you have an installed manager, the command below is another option. Choose one method. |
| Temporary `.ko` loaded with `insmod` | If you never configured startup loading, save your work and reboot. You can leave the live module alone. |
| Custom boot loading or an on-disk driver replacement | Follow the original installation guide to undo the startup changes and restore the stock files. Avoid running two loaders. |
| Custom `cecd` or helper services | Use `systemctl --user cat cecd.service` to identify overrides belonging to the previous patch. Back up and undo those changes and helper services using the original instructions. Keep unrelated settings. |

If your old version installed `/var/lib/fremont-cec/manage`, you can uninstall it with the following command. **Rollback alone keeps files and is insufficient for an upgrade.** If the manager is absent, use the applicable instructions above. Avoid using a newer uninstaller to remove an unknown installation.

```bash
sudo bash /var/lib/fremont-cec/manage uninstall
```

**2. Reboot normally and verify the stock components.** Run these read-only checks in a terminal on the target desktop.

```bash
cat /sys/module/cros_ec_cec/srcversion
ls -l /dev/cec*
systemctl --user show cecd.service -p ExecStart -p DropInPaths
```

On the kernel listed above, expect stock source version `BB4E55917AAF56D16A06438` and a CEC device. `ExecStart` should point to `/usr/bin/cecd -e` and `DropInPaths` should be clear of old patch files. Resolve any remaining overrides before continuing.

**3. Install the new package and reboot again.** Follow the [installation instructions](#install) to verify and install the ZIP or single script. Check status, TV navigation, sound and Steam volume before confirming. A further reboot without confirmation returns you to stock. To reinstall a previous release, uninstall this one, reboot and use the saved package.

<a id="install"></a>

## Installation and rollback

### Before you start

- Use Desktop Mode with your SteamOS account's `sudo` password. Check that HDMI-CEC is enabled on the TV and in Steam. Installation works offline and preserves the read-only system image.
- If you have an existing patch, first [remove the old version and verify the reboot](#upgrade). The installer refuses to overwrite a different installed version.
- Download [SHA256SUMS.txt](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/SHA256SUMS.txt) next to your chosen asset. Run `sha256sum --ignore-missing -c SHA256SUMS.txt` and verify that the downloaded filename shows `OK`. Inside the extracted ZIP you can also run `sha256sum -c SHA256SUMS`. These hashes check file integrity. The release has no digital signature.

### Option A · Desktop ZIP

1. Download [Fremont-CEC-3.9.10-v1.3.0.zip](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-3.9.10-v1.3.0.zip). Extract the entire archive and open `desktop/` in Dolphin. Keep the directory structure intact.
2. Run **1-Install.desktop**. Enter your password when prompted, save your work and reboot normally.
3. Wait 30–60 seconds after login. Run **2-Status.desktop**. Look for `1.1.0-fremont-pa3`, a bound CEC device and “Packaged cecd running”. “Next boot stock driver and cecd” is expected during the trial.
4. Move the Steam menu with the TV remote and check that releasing the key stops movement. Adjust the sound system's volume with both the TV remote and Steam. Check sound and, if you use it, resume from sleep.
5. **Only after a successful test**, run **3-Confirm.desktop** to keep the package. If menu and volume controls stay unresponsive, follow the [TV and ARC recovery steps](#arc-recovery). To return to stock software, reboot the Steam Machine without confirming the trial or use **4-Rollback.desktop** or **5-Uninstall.desktop** and reboot.

If your desktop blocks shortcuts, run the following commands from the verified extracted folder.

### Option B · Single offline installer

Download [install.sh](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/install.sh) and verify the checksum. Check compatibility before installation.

```bash
sudo bash ./install.sh --lang en check
sudo bash ./install.sh --lang en install
```

Reboot normally. Inspect the active components and the next boot mode.

```bash
sudo bash /var/lib/fremont-cec/manage --lang en status
```

Check sound, volume and navigation as in step 4 above. Confirmation requires a bound driver, verified services and a readable link state without a current fault. After confirmation, the next boot should show “patch after checks”.

```bash
sudo bash /var/lib/fremont-cec/manage --lang en confirm
```

The installer follows the system locale and accepts `--lang en` or `--lang zh-CN`. Both `bash ./install.sh --help` and `bash ./install.sh licenses` work without root.

| Action | Command | After reboot |
| --- | --- | --- |
| Roll back | `sudo bash /var/lib/fremont-cec/manage rollback` | Stock components, package files retained |
| Uninstall | `sudo bash /var/lib/fremont-cec/manage uninstall` | Stock components, package files and service removed |
| Retry | `sudo bash /var/lib/fremont-cec/manage trial` | One more trial if package files were retained |

The ZIP also includes `sudo bash ./rollback.sh` and `sudo bash ./uninstall.sh`. These actions leave the current session running until reboot. If you can edit the kernel command line, `fremont_cec.disable=1` skips one boot without consuming the scheduled mode.

### How the trial works

The [boot service](installer/fremont-cec.service) runs the [manager](installer/manage.sh) before login. It consumes the boot request and skips a busy stock driver. Once pa3 binds and exposes its link state, it publishes the programs under `/run/fremont-cec/` and temporary systemd user units under `/run/systemd/user/`. These start the session helper, select the patched CEC and audio executables and order SteamOS Manager after `cecd`.

Persistent files live under `/var/lib/fremont-cec/` and the unit and enablement link under `/etc/systemd/system/`. Rebooting discards the programs and service files in `/run`. Failed module insertion, device binding or runtime profile setup triggers an attempt to restore the stock driver. Only a successful persistent deployment schedules the next one. The installer leaves `/usr`, firmware, initramfs, home directories and Steam preferences intact.

<a id="results"></a>

## Hardware comparison and limits

Earlier tests used the same minimal daemon on a Fremont with a Hisense TV (HDMI 1) and Xiaomi Sound 2 Max wireless adapter (ARC). Each row covers one boot.

| Combination | Observation |
| --- | --- |
| pa3 + minimal cecd | Rebooted with cables untouched. Physical address `1.0.0.0`, playback address 4, audio address 5, zero kernel transmit timeouts. The TV remote moved the Steam menu and controlled volume. Steam changed and restored the reported volume, `29 → 25 → 29`. |
| Stock driver + same cecd | Correct physical address, then lost logical address. One TV poll and 14 address self-polls timed out. Five EC busy errors. Audio system undiscovered. |
| Back to pa3 + minimal cecd | Two initial failed claims triggered early local port recovery. The Xiaomi ARC cable was reconnected during the same window as a local port release and `cecd` restart. A runtime volume binding was refreshed afterwards. Menu navigation and volume returned, including `41 → 37 → 41` from Steam. |

A later boot still timed out while sending the device name and a mute key. With delayed replies, two Active Source responses completed and the TV remote controlled Steam and the speakers again. The TV had also restarted and the ARC connection had been refreshed. These observations cannot isolate the effect of the software.

The hardware test used per-user service overrides. The final build also removes the extra startup query (`4F 85`) that timed out during the test. The packaged installation and rollback were tested in isolation. A full machine reboot with this final installer and repeated overnight power cycles remain unverified.

<a id="diagnostics"></a>

## Diagnostics

```bash
sudo bash /var/lib/fremont-cec/manage status
systemctl --user show cecd.service -p ActiveState -p DropInPaths -p ExecStart
cat /sys/bus/cec/devices/cec*/../fremont_link
sudo journalctl -b -u fremont-cec.service --no-pager
sudo journalctl -b -k --no-pager | grep -Ei 'fremont-cec|cros.ec.cec|error writing CEC'
```

- `fremont_link` is a read-only snapshot. The first value counts driver faults. The second records the latest observed state. `0` untested, `1` fault, `2` peer traffic heard, `3` directed TV or audio transmission acknowledged, `4` valid audio status received afterwards. A previous state can persist. Test actual keys and sound as well.
- pa3 guards stalled address self-polls at about 520 ms. Consecutive faults increase the hold from 10 to 60 seconds. Relevant peer traffic can shorten the wait. It never invents a free-address response or replays an accepted key. Ordinary key events and long messages retain the kernel timeout budget.
- If the daemon is staged but unverified, check `DropInPaths`, the Steam CEC setting and `journalctl --user -b -u cecd.service`. Use `-b -1` to inspect the previous boot if available.

<a id="arc-recovery"></a>

### If HDMI-CEC stays unresponsive

On the tested Hisense TV and Xiaomi Sound 2 Max wireless adapter, the remote sometimes lost both Steam navigation and speaker volume while sound still played. When CEC kept timing out, rebooting the Steam Machine or restarting `cecd` and the volume service did not restore control. **Restart the TV and reconnect HDMI ARC.**

1. Save the logs above and stop sending probes. Leave the Steam Machine on and its HDMI cable connected.
2. Choose **Restart** in the TV system menu. Once it boots, unplug only the audio adapter's HDMI cable from the TV's ARC/eARC port. Wait about 10 seconds and reconnect it to the same port.
3. Return to the Steam input and wait 30–60 seconds. Check Steam audio, speaker volume from the TV remote and Steam menu navigation with the arrow keys.

Skip this procedure for an isolated timeout if controls still work. A [software rollback](#install) still requires a Steam Machine reboot to switch versions.

<a id="manual"></a>

## Advanced · Load only the driver for this boot

This procedure loads the [pa3 module](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/cros-ec-cec.ko) for this boot and leaves `cecd` unchanged. Use the [managed trial](#install) for the complete CEC 1.4 package.

Start on the stock driver in a maintenance session with no active CEC clients and no managed trial or persistent mode scheduled. A live switch interrupts CEC. Do not proceed if the device is busy or your kernel disallows unsigned modules. Leave [signature enforcement](https://docs.kernel.org/admin-guide/module-signing.html), lockdown and LoadPin settings intact.

**1. Inspect the device and files.** Open Bash in the directory containing the module. Compare the values with the compatibility and checksum tables. Both vermagic lines must match and the last line (reference count) must be `0`.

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
echo '07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6  cros-ec-cec.ko' | sha256sum -c - &&
sudo rmmod cros_ec_cec &&
{ sudo insmod ./cros-ec-cec.ko || sudo modprobe cros_ec_cec; }
```

**3. Verify binding.** Insertion can succeed even if the driver does not bind. Look for `1.1.0-fremont-pa3`, a CEC device such as `/dev/cec0`, and a link to `/sys/module/cros_ec_cec`. A checksum marked OK on its own is insufficient.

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

## Checksums, source and tests

| File | SHA-256 |
| --- | --- |
| [cros-ec-cec.ko](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/cros-ec-cec.ko) | `07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6` |
| [cecd](userspace/cecd.xz) after decompression | `a32125514f3ca664f67456f91c1b7847d31ae7519ea2fe87646e8469fa6f104d` |
| [cec-audio-control](userspace/cec-audio-control.xz) after decompression | `ecb0bfcb1c898bbdc6034e40e04c5eea85088df9d6e02e156e26a953c755cb7f` |
| Stock `cros-ec-cec.ko.zst` | `025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024` |
| Stock `/usr/bin/cecd` | `637bf27d4167c540a79fde615faa9cc837bda97fc4cb1440b74ba1e48ae6ac9d` |
| Stock `/usr/bin/cec-audio-control` | `03cdc0c717b40c313eada7534c0657c7645038e28999f63d40edb67204a4c7e9` |

The [driver](src/cros-ec-cec.c) is based on [Linux v7.2.15](https://github.com/gregkh/linux/blob/v7.2.15/drivers/media/cec/platform/cros-ec/cros-ec-cec.c) and retains [GPL-2.0-or-later](COPYING). The [offline user-space source ZIP](https://github.com/chen-coco/fremont-cec/releases/download/v1.3.0/Fremont-CEC-userspace-source-v1.3.0.zip) includes Valve sources, patches, locked dependencies, [rebuild script](userspace/rebuild.py) and [license notices](userspace/THIRD-PARTY.txt). The CEC patches retain [LGPL-2.1-or-later](userspace/COPYING.LESSER) and the audio changes retain [MIT](userspace/COPYING.MIT).

The tested binary build passed 1,124 `linux-cec` tests, 96 `cecd` tests and 3 audio service tests. Run the checks below as an ordinary Linux user with Bash, Python 3.13+, a C compiler, kmod, xz and PyGObject. The driver tests simulate the EC, the installer uses redirected paths and simulated kmod/systemd, and desktop tests mock the privilege prompt. Run `python3 -B installer/build.py` to rebuild the offline script.

```bash
sha256sum -c SHA256SUMS
python3 -B installer/build.py --check
testdir=$(mktemp -d)
cc -std=gnu11 -I src tests/test-guard.c -o "$testdir/test-guard" && "$testdir/test-guard"
python3 -I -B userspace/test_session.py
python3 -B tests/installer-test.py
python3 -B tests/desktop-test.py
```

To recreate the assets, extract the dedicated source ZIP and replace `/path/to/sources` below with its `sources/` directory. Use a new output directory. The [packager](installer/package.py) verifies all inputs and checks both archives locally.

```bash
python3 -B installer/package.py /path/to/sources ./release-output
```
