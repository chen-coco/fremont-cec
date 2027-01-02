#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Fremont HDMI-CEC 1.3.0. Never writes /usr, firmware or initramfs.
# Corresponding sources and notices are in the matching v1.3.0 release.
# https://github.com/chen-coco/fremont-cec/releases/tag/v1.3.0
set -Eeuo pipefail
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
unset CDPATH BASH_ENV ENV
umask 077
K=7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2
VER=1.1.0-fremont-pa3
SRC=F19BFA18AF920701380A105
ORIG=025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024
ORIG_SRC=BB4E55917AAF56D16A06438
MODHASH=__KO_HASH__
CECDHASH=__CECD_HASH__
AUDIOHASH=__AUDIO_HASH__
SESSIONHASH=__SESSION_HASH__
ORIG_CECD=637bf27d4167c540a79fde615faa9cc837bda97fc4cb1440b74ba1e48ae6ac9d
ORIG_AUDIO=03cdc0c717b40c313eada7534c0657c7645038e28999f63d40edb67204a4c7e9
ORIG_UNIT=02a7714501a4d6ae43e9c5e398168c8cffe80b8a9366d7ce52450808c779fa4d
ORIG_AUDIO_UNIT=b2656fa5ae82b553d45dc1a1fda8542102f1782610baa03638d4bab01a61bc2a
ORIG_SOCKET=81df0cd3b337693355af922058e31b8fb463f8f0cd78ffb84d82ad4c08daa219
ORIG_MANAGER_UNIT=50d1efc0950f853dafe4f8a7402eb6b99e840b875da4ea238bd5e999fe2047a8
D=/var/lib/fremont-cec
R=/run/fremont-cec
USER_UNITS=/run/systemd/user
PROFILE=$USER_UNITS/cecd.service.d/95-fremont-cec.conf
AUDIO_PROFILE=$USER_UNITS/cec-audio-control.service.d/95-fremont-cec.conf
MANAGER_PROFILE=$USER_UNITS/steamos-manager.service.d/95-fremont-cec.conf
SESSION_UNIT=$USER_UNITS/fremont-cec-session.service
PROFILES=("$SESSION_UNIT" "$MANAGER_PROFILE" "$AUDIO_PROFILE" "$PROFILE")
UNIT=fremont-cec.service
U=/etc/systemd/system/$UNIT
LINK=/etc/systemd/system/multi-user.target.wants/$UNIT
M=/sys/module/cros_ec_cec
MOD=cros_ec_cec
TAG=fremont-cec-v1.3
ui=en
select_language() {
    local loc=${LC_ALL:-${LC_MESSAGES:-${LANGUAGE:-${LANG:-C}}}}
    case ${loc,,} in zh|zh_*|zh-*|zh.*|zh:*) ui=zh-CN;; *) ui=en;; esac
}
say() {
    if [[ $ui == zh-CN ]]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
die() { say "Stopped. $1" "停止：$2" >&2; exit 1; }
usage() {
    say "Fremont HDMI-CEC 1.3.0 | SteamOS 3.9.10 | unsigned pa3 module + CEC 1.4" \
        "Fremont HDMI-CEC 1.3.0 | SteamOS 3.9.10 | 未签名 pa3 模块 + CEC 1.4"
    say "Usage  sudo bash $0 [--lang en|zh-CN] [action]" \
        "用法  sudo bash $0 [--lang en|zh-CN] [操作]"
    say "check      Verify hardware, kernel and stock components" "check      检查机型、内核、官方驱动和 CEC 程序"
    say "licenses   Print notices from install.sh without sudo" "licenses   用 install.sh 查看许可证，无需 sudo"
    say "install    Install for one boot, then reboot" "install    安排下次开机试用一次，完成后请重启"
    say "status     Show current and next boot state" "status     查看当前和下次启动状态"
    say "confirm    Keep a tested trial across reboots" "confirm    确认保留已试用的补丁"
    say "trial      Schedule another one-boot trial" "trial      再次安排一次试用"
    say "rollback   Disable and reboot to stock, keeping files" "rollback   停用并保留文件，重启后使用官方驱动"
    say "uninstall  Remove package files, then reboot" "uninstall  卸载本包，完成后请重启"
    say "An unconfirmed trial returns to stock on the following reboot." \
        "试用后不执行 confirm，再重启一次将使用官方驱动和 cecd。"
}
readval() { if [[ -r $1 ]]; then cat "$1"; fi; }
checkhash() { local actual; actual=$(sha256sum -- "$1") || return 1; [[ ${actual%% *} == "$2" ]]; }
owned() {
    [[ -d $D && ! -L $D && $(stat -c '%u:%a' "$D") == 0:700 &&
       $(readval "$D/owner") == "$TAG" ]]
}
mine() { [[ $(readval "$M/version") == "$VER" && $(readval "$M/srcversion") == "$SRC" ]]; }
original() { [[ $(readval "$M/srcversion") == "$ORIG_SRC" ]] && ! mine; }
bound() {
    local node=/sys/bus/cec/devices/cec0
    [[ -e $node && -c /dev/cec0 && $(readlink -f "$node/../driver/module" 2>/dev/null) == "$M" ]]
}
link_snapshot() {
    local value
    value=$(readval /sys/bus/cec/devices/cec0/../fremont_link) || return 1
    [[ $value =~ ^[0-9]+[[:space:]][0-4]$ ]] || return 1
    printf '%s\n' "$value"
}
ready() {
    local i
    for ((i=0;i<50;i++)); do
        if "$1" && bound; then return 0; fi
        sleep 0.1
    done
    return 1
}
check_host() {
    local r f cap
    r=$(uname -r)
    say "Kernel $r" "内核 $r"
    [[ $(uname -m) == x86_64 && $r == "$K" ]] || die "Kernel mismatch. This build requires $K." "内核不匹配，需要 $K。"
    [[ $(readval /sys/class/dmi/id/sys_vendor) == Valve &&
       $(readval /sys/class/dmi/id/product_name) == Fremont ]] || die "This driver requires Valve Fremont." "仅匹配 Valve Fremont。"
    [[ -d /run/systemd/system ]] || die "SteamOS must be running systemd." "需要由 systemd 启动的 SteamOS。"
    for f in /sys/bus/cec/devices/cec[0-9]*; do
        [[ ! -e $f || ${f##*/} == cec0 ]] || die "Only a single CEC adapter is supported." "仅支持单个 CEC 适配器。"
    done
    for cap in modinfo modprobe insmod rmmod sha256sum base64 xz flock sync systemctl mktemp install stat readlink grep pgrep python3 fuser cec-ctl wpctl pw-dump busctl varlinkctl journalctl; do
        command -v "$cap" >/dev/null || die "Missing tool $cap." "缺少 $cap"
    done
    [[ $(readval /proc/sys/kernel/modules_disabled) == 0 ]] || die "The kernel has disabled module loading." "内核禁止加载模块。"
    case $(readval /sys/module/module/parameters/sig_enforce) in
        1|Y|y) die "This kernel enforces signatures. The module has no vendor signature." "内核强制验签，本包没有厂商签名。";;
    esac
    case $(readval /sys/kernel/security/lockdown) in
        *"[integrity]"*|*"[confidentiality]"*) die "Kernel lockdown prevents this installation." "内核锁定模式不支持本包。";;
    esac
    case ",$(readval /sys/kernel/security/lsm)," in
        *,loadpin,*) die "LoadPin detected. Keeping the stock driver." "检测到 LoadPin，保留原驱动。";;
    esac
    f=$(modinfo -n "$MOD") || die "Stock module not found." "未找到官方模块。"
    [[ "$f" -ef "/usr/lib/modules/$K/kernel/drivers/media/cec/platform/cros-ec/cros-ec-cec.ko.zst" ]] ||
        die "Unexpected stock module location or another replacement is installed." "原驱动路径异常或已有其他替代驱动。"
    checkhash "$f" "$ORIG" || die "Stock driver checksum differs from the target SteamOS 3.9.10 package." "原驱动文件与 3.9.10 稳定包不符。"
    checkhash /usr/lib/systemd/user/cec-audio-control.service "$ORIG_AUDIO_UNIT" &&
        checkhash /usr/lib/systemd/user/cec-audio-control.socket "$ORIG_SOCKET" &&
        checkhash /usr/lib/systemd/user/steamos-manager.service "$ORIG_MANAGER_UNIT" &&
        checkhash /usr/bin/cecd "$ORIG_CECD" &&
        checkhash /usr/bin/cec-audio-control "$ORIG_AUDIO" &&
        checkhash /usr/lib/systemd/user/cecd.service "$ORIG_UNIT" ||
        die "Stock CEC programs or user unit differ from the tested build." "原厂 CEC 程序或用户服务与测试版本不符。"
    say "Hardware, driver and stock CEC software verified." "机型、原厂驱动和 CEC 程序校验通过。"
}
check_payload() {
    local ko=$1/cros-ec-cec.ko
    checkhash "$ko" "$MODHASH" || die "Patch module checksum mismatch." "补丁模块校验不通过。"
    checkhash "$1/cecd" "$CECDHASH" || die "CEC 1.4 daemon checksum mismatch." "cecd 校验不通过。"
    checkhash "$1/cec-audio-control" "$AUDIOHASH" || die "Audio service checksum mismatch." "音量服务校验不通过。"
    checkhash "$1/session.py" "$SESSIONHASH" || die "Recovery helper checksum mismatch." "恢复脚本校验不通过。"
    [[ $(modinfo -F name "$ko") == "$MOD" &&
       $(modinfo -F version "$ko") == "$VER" &&
       $(modinfo -F srcversion "$ko") == "$SRC" &&
       $(modinfo -F vermagic "$ko") == "$(modinfo -F vermagic "$MOD")" ]] ||
        die "Module name, version, srcversion or vermagic mismatch." "模块名称、版本、srcversion 或 vermagic 不符。"
}
# Userspace components are published together in /run, before login.
# No files in a Steam user's home or in /usr are modified.
profile_text() {
    case $1 in
        "$PROFILE")
            printf '%s\n' '[Unit]' 'Wants=fremont-cec-session.service' \
                '[Service]' 'ExecStart=' "ExecStart=$R/cecd -e"
            cat <<'STOP'
ExecStopPost=-/usr/bin/bash -c 'if test "$$SERVICE_RESULT" = success && grep -qx "1[.]1[.]0-fremont-pa3" /sys/module/cros_ec_cec/version && grep -qx 0 /sys/module/cros_ec_cec/refcnt && test -w /dev/cec0 && ! /usr/bin/fuser -s /dev/cec0; then /usr/bin/cec-ctl -d /dev/cec0 -s --clear; fi'
STOP
            ;;
        "$AUDIO_PROFILE")
            printf '%s\n' '[Unit]' 'After=cecd.service' '[Service]' 'ExecStart=' \
                "ExecStart=$R/cec-audio-control -d \"\""
            ;;
        "$MANAGER_PROFILE") printf '%s\n' '[Unit]' 'After=cecd.service';;
        "$SESSION_UNIT")
            cat <<UNITFILE
[Unit]
Description=Fremont CEC recovery and HDMI volume fallback
After=cecd.service
PartOf=cecd.service
ConditionPathExistsGlob=/sys/bus/platform/drivers/cros-ec-cec/cros-ec-cec.*/fremont_link

[Service]
Type=exec
ExecStart=/usr/bin/python3 -I -B $R/session.py
NoNewPrivileges=yes
TimeoutStopSec=4s
UMask=0077
UNITFILE
            ;;
        *) return 1;;
    esac
}
check_profile_paths() {
    local dir f name
    for dir in /etc/systemd/user /etc/xdg/systemd/user "$USER_UNITS" /usr/lib/systemd/user; do
        for name in cecd.service cec-audio-control.service cec-audio-control.socket steamos-manager.service fremont-cec-session.service; do
            for f in "$dir/$name" "$dir/$name.d"/*.conf; do
                if [[ $dir == /usr/lib/systemd/user && $name != fremont-cec-session.service && $f == "$dir/$name" ]]; then
                    continue
                fi
                case "$f" in
                    "$PROFILE"|"$MANAGER_PROFILE"|"$AUDIO_PROFILE"|"$SESSION_UNIT")
                        # A previously staged profile is legitimate only for this boot.
                        if owned && [[ ! -L $f && -f $f && $(readval "$f") == "$(profile_text "$f")" ]]; then
                            continue
                        fi;;
                esac
                [[ ! -e $f && ! -L $f ]] ||
                    die "Another CEC or manager override exists at $f." "检测到其他 CEC 或管理器配置 $f。"
            done
        done
    done
}
prepare_runtime() {
    local dir file idx
    for dir in "$USER_UNITS" "$USER_UNITS"/{cecd,cec-audio-control,steamos-manager}.service.d; do
        if [[ ! -e $dir && ! -L $dir ]]; then mkdir -m 0755 -- "$dir"; fi
        [[ -d $dir && ! -L $dir && $(stat -c '%u:%a' "$dir") == 0:755 ]] ||
            die "Unexpected runtime unit directory $dir." "运行时服务目录权限异常 $dir。"
    done
    mkdir -m 0755 -- "$R"
    runtime_created=1
    for file in cecd cec-audio-control; do
        install -m 0755 "$D/$file" "$R/$file"
        [[ -x $R/$file ]] || die "Cannot execute $R/$file." "无法执行 $R/$file。"
    done
    install -m 0644 "$D/session.py" "$R/session.py"
    for idx in "${!PROFILES[@]}"; do
        file=${PROFILES[idx]}
        [[ ! -e $file && ! -L $file ]] || die "Runtime file exists at $file." "运行时文件已存在 $file。"
        profile_text "$file" > "$R/override.$idx"
        chmod 0644 "$R/override.$idx"
    done
}
publish_profiles() {
    local idx
    for idx in "${!PROFILES[@]}"; do
        ln -T "$R/override.$idx" "${PROFILES[idx]}"
        profile_created=$((idx + 1))
    done
}
profile_ok() {
    local f
    [[ -x $R/cecd && -x $R/cec-audio-control && -r $R/session.py ]] &&
        checkhash "$R/cecd" "$CECDHASH" && checkhash "$R/cec-audio-control" "$AUDIOHASH" &&
        checkhash "$R/session.py" "$SESSIONHASH" || return 1
    for f in "${PROFILES[@]}"; do
        [[ -f $f && ! -L $f && $(readval "$f") == "$(profile_text "$f")" ]] || return 1
    done
}
daemon_running() {
    local pid found=0
    while read -r pid; do
        [[ /proc/$pid/exe -ef "$R/cecd" ]] || return 1
        found=1
    done < <(pgrep -x cecd)
    ((found)) || return 1
    # The helper is an isolated interpreter, not an executable named session.py.
    found=0
    while read -r pid; do
        [[ /proc/$pid/exe -ef /usr/bin/python3 ]] || return 1
        found=1
    done < <(pgrep -fx "/usr/bin/python3 -I -B $R/session[.]py")
    ((found)) || return 1
    # Socket activation may leave the provider idle. Never accept a running stock provider.
    while read -r pid; do
        [[ /proc/$pid/exe -ef "$R/cec-audio-control" ]] || return 1
    done < <(pgrep -f '^/[^ ]*/cec-audio-control( |$)')
    return 0
}
managed_unit() {
    [[ ! -L $U && -f $U ]] && grep -qxF "# $TAG" "$U"
}
own_links() {
    if [[ -e $U || -L $U ]]; then managed_unit || die "Another service owns this unit file." "同名服务不属于本包。"; fi
    if [[ -e $LINK || -L $LINK ]]; then
        [[ -L $LINK && $(readlink -m "$LINK") == "$U" ]] || die "Another service owns this startup link." "同名启动项不属于本包。"
    fi
}
arm() {
    # A failed sync must not leave a new trial or persistent boot scheduled.
    printf '%s\n' "$1" > "$D/new-state"
    mv -fT "$D/new-state" "$D/armed"
    if ! sync -f "$D"; then
        rm -f -- "$D/armed"
        die "Could not save the boot mode. Patch disabled." "无法保存开机状态，已停用补丁。"
    fi
}
stage=
newdir=0
newunit=0
restore=0
runtime_created=0
profile_created=0
on_exit() {
    local rc=$?
    trap - EXIT INT TERM HUP
    set +e
    local idx
    for ((idx=0; idx<profile_created; ++idx)); do
        if [[ ${PROFILES[idx]} -ef $R/override.$idx ]]; then rm -f -- "${PROFILES[idx]}"; fi
    done
    if ((runtime_created)); then
        rm -f -- "$R/cecd" "$R/cec-audio-control" "$R/session.py" "$R"/override.{0..3}
        rmdir -- "$R" 2>/dev/null
    fi
    if ((restore)); then
        say "The patch did not load or bind. Trying to restore the stock driver." "补丁未完成加载或绑定，正在恢复原驱动。" >&2
        if mine; then rmmod "$MOD"; fi
        if [[ ! -d $M ]]; then modprobe "$MOD"; fi
        if ready original; then
            say "Stock driver restored." "原驱动已恢复。"
        else
            say "Could not verify restoration. Reboot to skip the patch on the next boot." "未确认恢复。请重启，下一次启动不会再尝试补丁。" >&2
        fi
    fi
    if [[ -n $stage ]]; then
        rm -f -- "$stage"/{owner,manage,cros-ec-cec.ko,cecd,cec-audio-control,session.py,service}
        rmdir -- "$stage" 2>/dev/null
    fi
    if ((newdir)); then
        rm -f -- "$D"/{armed,new-state}
        if ((newunit)) && managed_unit; then
            if [[ -L $LINK && $(readlink -m "$LINK") == "$U" ]]; then rm -f -- "$LINK"; fi
            rm -f -- "$U"
            systemctl daemon-reload
        fi
        rm -f -- "$D"/{owner,manage,cros-ec-cec.ko,cecd,cec-audio-control,session.py,service}
        rmdir -- "$D" 2>/dev/null
    fi
    exit "$rc"
}
trial() {
    check_host
    check_profile_paths
    owned || die "Invalid installation directory." "安装目录校验失败。"
    own_links
    managed_unit || die "Service file missing." "服务文件缺失。"
    check_payload "$D"
    systemctl enable "$UNIT" || die "Could not enable the service." "无法启用开机服务。"
    arm trial
    say "One trial is scheduled for the next boot. Reboot normally." "已安排下次启动试用一次。请正常重启。"
    say "Test menu keys and volume, then run sudo bash $D/manage confirm to keep both. Otherwise reboot again for stock." "试用菜单方向键和音量，正常后运行 sudo bash $D/manage confirm 。未确认时再重启自动恢复原厂驱动和 cecd。"
}
install_pack() {
    local existing=''
    check_host
    check_profile_paths
    if [[ ! -L $D && -f $D/owner && ! -L $D/owner ]]; then
        existing=$(readval "$D/owner")
    fi
    if [[ $existing == fremont-cec-v* && $existing != "$TAG" ]]; then
        die "Another Fremont CEC version is installed. Use its original uninstaller, reboot to stock and retry. Rollback alone retains the files." "检测到其他版本的 Fremont CEC。请用原版本的卸载方式移除，重启恢复原厂后再安装。仅回滚会保留文件。"
    fi
    if owned; then
        checkhash "$D/cros-ec-cec.ko" "$MODHASH" && checkhash "$D/cecd" "$CECDHASH" &&
            checkhash "$D/cec-audio-control" "$AUDIOHASH" && checkhash "$D/session.py" "$SESSIONHASH" ||
            die "Different build or invalid files. Nothing overwritten. Use the original uninstaller, reboot to stock and retry." "已有其他版本或文件校验异常，未覆盖。升级前先用原安装包卸载，重启恢复原厂后再安装。"
        [[ ! -e $D/armed ]] || die "A trial is already scheduled or persistent mode is enabled. Use status to inspect it." "已安排试用或已启用。可用 status 查看。"
        trial
        return
    fi
    [[ ! -e $D && ! -L $D && ! -e $U && ! -L $U && ! -e $LINK && ! -L $LINK ]] ||
        die "A file with this name already exists. Nothing overwritten." "已有同名文件，未覆盖。"
    if ! original || ! bound; then
        die "Could not verify a bound stock CEC device. Reboot with the stock driver and check again." "未检测到正常绑定的官方 CEC 设备。请先在原系统重启检查。"
    fi
    stage=$(mktemp -d /var/lib/.fremont-cec.XXXXXXXX)
    printf '%s\n' "$TAG" > "$stage/owner"
    unpack_payload "$stage"
    check_payload "$stage"
    chmod 700 "$stage/manage"
    chmod 600 "$stage/cros-ec-cec.ko" "$stage/cecd" "$stage/cec-audio-control" "$stage/session.py"
    mv -T "$stage" "$D"
    stage=
    newdir=1
    newunit=1
    install -m 0644 "$D/service" "$U"
    systemctl daemon-reload || die "Could not reload systemd." "无法重新加载 systemd 配置。"
    trial
    newdir=0
    newunit=0
}
boot() {
    owned || die "Unrecognized installation directory." "无法识别安装目录。"
    [[ -f $D/armed ]] || return 0
    local mode
    mode=$(readval "$D/armed")
    mv -fT "$D/armed" "$D/consumed"
    sync -f "$D"
    [[ $mode == trial || $mode == persistent ]] || die "Invalid boot mode." "启动状态无效。"
    check_host
    check_profile_paths
    check_payload "$D"
    if systemctl is-active --quiet systemd-user-sessions.service; then
        die "User sessions are already open. Refusing a live switch." "用户会话已开放，拒绝热切换。"
    fi
    if [[ ! -d $M ]]; then modprobe "$MOD"; fi
    ready original || die "The stock driver did not finish binding. Skipping the switch." "原驱动尚未完成设备绑定，本次不切换。"
    [[ $(readval "$M/refcnt") == 0 ]] || die "CEC device in use. Skipping the switch." "设备已被占用，本次不切换。"
    prepare_runtime
    restore=1
    rmmod "$MOD" || die "Stock driver busy. No forced unload attempted." "原驱动正被使用，未强制卸载。"
    insmod "$D/cros-ec-cec.ko" || die "Failed to load the patch." "加载补丁失败。"
    ready mine || die "The patch did not bind to the CEC device." "补丁未绑定 CEC 设备。"
    link_snapshot >/dev/null || die "Missing pa3 link status." "无法读取 pa3 链路状态。"
    publish_profiles
    profile_ok || die "Runtime service setup failed." "运行时服务配置校验失败。"
    cat /proc/sys/kernel/random/boot_id > "$D/last-good"
    if [[ $mode == persistent ]]; then arm persistent; fi
    restore=0
    runtime_created=0
    profile_created=0
    rm -f -- "$R"/override.{0..3} || :
    say "Fremont CEC $VER bound in $mode mode. CEC 1.4, audio and recovery services staged for login." "Fremont CEC $VER 已绑定，模式 $mode。登录时将启用 CEC 1.4、音量及恢复服务。"
}
confirm() {
    local snapshot
    check_host
    check_profile_paths
    if ! owned || ! managed_unit || ! mine || ! bound; then
        die "Patch missing or not bound on this boot." "本次未加载补丁或未绑定设备。"
    fi
    [[ -s $D/last-good && -r /proc/sys/kernel/random/boot_id &&
       $(readval "$D/last-good") == "$(readval /proc/sys/kernel/random/boot_id)" ]] ||
        die "Install a trial and reboot first." "请先按 install 试用并重启。"
    own_links
    check_payload "$D"
    profile_ok && daemon_running ||
        die "Verify cecd, recovery and HDMI volume services. Check Steam CEC settings and overrides." "未检测到本包的守护程序或恢复服务，请检查 Steam 的 CEC 设置和个人服务覆盖。"
    snapshot=$(link_snapshot) && [[ ${snapshot##* } != 1 ]] ||
        die "CEC link unavailable. Check menu, sound and volume before confirming." "CEC 链路异常。请先确认菜单、声音和音量都正常再保留补丁。"
    systemctl enable "$UNIT" || die "Could not enable the service." "无法启用开机服务。"
    arm persistent
    say "Confirmed. Future boots will recheck the driver and CEC software." "已确认。后续启动仍会核对驱动和 CEC 程序。"
}
revert() {
    if [[ ! -e $D && ! -L $D && ! -e $U && ! -L $U && ! -e $LINK && ! -L $LINK ]]; then
        say "Package absent. If the patch is currently loaded, reboot to restore the stock driver." "未安装。若本次已加载补丁，重启后回到原驱动。"
        return
    fi
    owned || die "Invalid ownership marker. No files removed." "目录标记异常，未删除任何文件。"
    own_links
    rm -f -- "$D/armed" "$D/new-state" "$D/last-good"
    if [[ -L $LINK ]]; then rm -f -- "$LINK"; fi
    if [[ $1 == uninstall ]]; then
        rm -f -- "$U" "$D/manage" "$D/service" "$D/cros-ec-cec.ko" "$D/cecd" "$D/cec-audio-control" "$D/session.py" "$D/owner" "$D/consumed"
        rmdir -- "$D" || say "Other files in this directory were preserved." "保留目录中的非本包文件。"
        say "Package uninstalled." "已卸载本包。"
    else
        say "Patch disabled. Files retained for a future trial." "已停用补丁，保留文件供重新试用。"
    fi
    systemctl daemon-reload
    say "Stock files are unchanged. Reboot normally to restore the stock driver and cecd." "原文件未被修改。请正常重启以恢复原厂驱动和 cecd。"
}
status() {
    local running snapshot
    running=$(uname -r)
    say "Running kernel $running" "运行内核 $running"
    if mine; then say "Current driver  $VER" "当前驱动  $VER"
    elif original; then say "Current driver  3.9.10 stock" "当前驱动  3.9.10 官方版本"
    else say "Current driver  not loaded or another version" "当前驱动  未加载或其他版本"; fi
    if bound; then say "CEC device bound" "CEC 设备已绑定"; else say "No CEC binding detected" "未检测到 CEC 绑定"; fi
    if mine && snapshot=$(link_snapshot); then
        say "CEC faults and last state  $snapshot" "CEC 累计故障数及最近状态  $snapshot"
        if [[ ${snapshot##* } == 1 ]]; then
            say "If menu and volume stay unresponsive on the tested setup, restart the TV and reconnect HDMI ARC." \
                "若实测组合的菜单和音量持续无响应，请重启电视并重新连接 HDMI ARC。"
        fi
    fi
    if profile_ok && daemon_running; then
        say "Packaged cecd running  CEC 1.4, recovery active" "本包 cecd 运行中  CEC 1.4，恢复服务已运行"
    elif profile_ok; then
        say "CEC 1.4 staged, packaged cecd not verified running" "已配置 CEC 1.4，尚未确认本包 cecd 正在运行"
    else
        say "No verified CEC 1.4 runtime profile" "未检测到本包的 CEC 1.4 运行时配置"
    fi
    if owned; then
        case $(readval "$D/armed") in
            trial) say "Next boot  one trial" "下次启动  试用一次";;
            persistent) say "Next boot  patch after checks" "下次启动  校验后启用补丁";;
            *) say "Next boot  stock driver and cecd" "下次启动  原厂驱动和 cecd";;
        esac
    else say "Package not installed." "本包未安装"; fi
}
main() {
    local action='' lang='' arg
    select_language
    while (( $# )); do
        arg=$1
        shift
        case "$arg" in
            --lang|--lang=*)
                [[ -z $lang ]] || die "Use --lang only once." "--lang 只可指定一次。"
                if [[ $arg == --lang ]]; then
                    (( $# )) || die "Use --lang en or --lang zh-CN." "请使用 --lang en 或 --lang zh-CN。"
                    lang=$1
                    shift
                else
                    lang=${arg#--lang=}
                fi
                case "${lang,,}" in
                    zh|zh-cn|zh_cn) ui=zh-CN;;
                    en|en-us|en_us) ui=en;;
                    *) die "Use --lang en or --lang zh-CN." "请使用 --lang en 或 --lang zh-CN。";;
                esac
                ;;
            check|install|status|confirm|trial|rollback|uninstall|licenses|boot|help|--help|-h)
                [[ -z $action ]] || die "Provide exactly one action." "一次只能指定一个操作。"
                action=$arg
                ;;
            *) die "Unknown argument. See --help." "无法识别参数，请查看 --help。";;
        esac
    done
    if [[ -z $action ]]; then
        if declare -F unpack_payload >/dev/null; then action=install; else action=status; fi
    fi
    case "$action" in
        help|--help|-h) usage; return 0;;
        licenses)
            declare -F show_licenses >/dev/null || die "Run bash ./install.sh licenses" "请执行 bash ./install.sh licenses"
            show_licenses; return 0;;
        install) declare -F unpack_payload >/dev/null ||
            die "Use install.sh to install, or trial to re-enable." "请通过 install.sh 安装，或用 trial 重新试用。";;
    esac
    [[ $EUID == 0 ]] || die "Run sudo bash $0 $action" "请使用 sudo bash $0 $action"
    exec 9>/run/fremont-cec.lock
    flock -n 9 || die "Another operation is in progress." "另一个操作正在运行。"
    trap on_exit EXIT
    trap 'exit 130' INT TERM HUP
    case "$action" in
        check) check_host; check_profile_paths;;
        status) status;;
        install)
            say "Unsigned experimental module. Stock files stay in place. Reboot to start the trial." \
                "本包为未签名的实验模块。将保留官方文件，安装后重启开始试用。"
            install_pack;;
        trial) trial;;
        confirm) confirm;;
        rollback|uninstall) revert "$action";;
        boot) [[ $0 == "$D/manage" && -n ${INVOCATION_ID:-} ]] || die "Reserved for the boot service." "仅限开机服务。"; boot;;
        *) die "Available actions are check / install / status / confirm / trial / rollback / uninstall." "可用操作 check / install / status / confirm / trial / rollback / uninstall";;
    esac
}
