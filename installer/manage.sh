#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Fremont HDMI-CEC recovery 1.1.0. Never writes /usr, firmware or initramfs.
set -Eeuo pipefail
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
unset CDPATH BASH_ENV ENV
umask 077
K=7.2.15-valve-stable3.9-3-1-neptune-72-g113d0e79f3b2
VER=1.1.0-fremont
ORIG=025a6de2c062fd46d1901587e258454df303cc5db1e649313f4ee218dd42d024
ORIG_SRC=BB4E55917AAF56D16A06438
MODHASH=__KO_HASH__
D=/var/lib/fremont-cec
UNIT=fremont-cec.service
U=/etc/systemd/system/$UNIT
LINK=/etc/systemd/system/multi-user.target.wants/$UNIT
M=/sys/module/cros_ec_cec
MOD=cros_ec_cec
TAG=fremont-cec-v1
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
    say "Fremont HDMI-CEC 1.1.0 | SteamOS 3.9.10 | unsigned test module" \
        "Fremont HDMI-CEC 1.1.0 | SteamOS 3.9.10 | 未签名的实验模块"
    say "Usage  sudo bash $0 [--lang en|zh-CN] [action]" \
        "用法  sudo bash $0 [--lang en|zh-CN] [操作]"
    say "check      Verify hardware, kernel and stock driver" "check      检查机型、内核与官方驱动"
    say "install    Install for one boot, then reboot" "install    安排下次开机试用一次，完成后请重启"
    say "status     Show current and next boot state" "status     查看当前和下次启动状态"
    say "confirm    Keep a tested trial across reboots" "confirm    确认保留已试用的补丁"
    say "trial      Schedule another one-boot trial" "trial      再次安排一次试用"
    say "rollback   Disable and reboot to stock, keeping files" "rollback   停用并保留文件，重启后使用官方驱动"
    say "uninstall  Remove package files, then reboot" "uninstall  卸载本包，完成后请重启"
    say "An unconfirmed trial returns to stock on the following reboot." \
        "试用后不执行 confirm，再重启一次将使用官方驱动。"
}
readval() { if [[ -r $1 ]]; then cat "$1"; fi; }
checkhash() { local actual; actual=$(sha256sum -- "$1") || return 1; [[ ${actual%% *} == "$2" ]]; }
owned() {
    [[ -d $D && ! -L $D && $(stat -c '%u:%a' "$D") == 0:700 &&
       $(readval "$D/owner") == "$TAG" ]]
}
mine() { [[ $(readval "$M/version") == "$VER" ]]; }
original() { [[ $(readval "$M/srcversion") == "$ORIG_SRC" ]] && ! mine; }
bound() {
    local node
    for node in /sys/bus/cec/devices/cec[0-9]*; do
        [[ -e $node && -c /dev/${node##*/} ]] || continue
        [[ $(readlink -f "$node/../driver/module" 2>/dev/null) == "$M" ]] && return 0
    done
    return 1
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
    for cap in modinfo modprobe insmod rmmod sha256sum base64 flock sync systemctl mktemp install stat readlink grep; do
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
    say "Hardware and stock driver verified." "机型及原驱动校验通过。"
}
check_ko() {
    checkhash "$1" "$MODHASH" || die "Patch module checksum mismatch." "补丁模块校验不通过。"
    [[ $(modinfo -F name "$1") == "$MOD" &&
       $(modinfo -F version "$1") == "$VER" &&
       $(modinfo -F vermagic "$1") == "$(modinfo -F vermagic "$MOD")" ]] ||
        die "Module name, version or vermagic mismatch." "模块名称、版本或 vermagic 不符。"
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
on_exit() {
    local rc=$?
    trap - EXIT INT TERM HUP
    set +e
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
        rm -f -- "$stage"/{owner,manage,cros-ec-cec.ko,service}
        rmdir -- "$stage" 2>/dev/null
    fi
    if ((newdir)); then
        rm -f -- "$D"/{armed,new-state}
        if ((newunit)) && managed_unit; then
            if [[ -L $LINK && $(readlink -m "$LINK") == "$U" ]]; then rm -f -- "$LINK"; fi
            rm -f -- "$U"
            systemctl daemon-reload
        fi
        rm -f -- "$D"/{owner,manage,cros-ec-cec.ko,service}
        rmdir -- "$D" 2>/dev/null
    fi
    exit "$rc"
}
trial() {
    check_host
    owned || die "Invalid installation directory." "安装目录校验失败。"
    own_links
    managed_unit || die "Service file missing." "服务文件缺失。"
    check_ko "$D/cros-ec-cec.ko"
    systemctl enable "$UNIT" || die "Could not enable the service." "无法启用开机服务。"
    arm trial
    say "One trial is scheduled for the next boot. Reboot normally." "已安排下次启动试用一次。请正常重启。"
    say "After testing, run sudo bash $D/manage confirm to keep it. Otherwise reboot again to return to the stock driver." "试用正常后运行 sudo bash $D/manage confirm 。未确认时再次重启自动回到原驱动。"
}
install_pack() {
    check_host
    if owned; then
        checkhash "$D/cros-ec-cec.ko" "$MODHASH" ||
            die "Different build or invalid module. Nothing overwritten. Uninstall the old version, reboot into the stock driver and try again." "已有其他版本或模块校验异常，未覆盖。升级前先用原安装包卸载，重启恢复官方驱动后再安装。"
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
    check_ko "$stage/cros-ec-cec.ko"
    chmod 700 "$stage/manage"
    chmod 600 "$stage/cros-ec-cec.ko"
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
    check_ko "$D/cros-ec-cec.ko"
    if systemctl is-active --quiet systemd-user-sessions.service; then
        die "User sessions are already open. Refusing a live switch." "用户会话已开放，拒绝热切换。"
    fi
    if [[ ! -d $M ]]; then modprobe "$MOD"; fi
    ready original || die "The stock driver did not finish binding. Skipping the switch." "原驱动尚未完成设备绑定，本次不切换。"
    [[ $(readval "$M/refcnt") == 0 ]] || die "CEC device in use. Skipping the switch." "设备已被占用，本次不切换。"
    restore=1
    rmmod "$MOD" || die "Stock driver busy. No forced unload attempted." "原驱动正被使用，未强制卸载。"
    insmod "$D/cros-ec-cec.ko" || die "Failed to load the patch." "加载补丁失败。"
    ready mine || die "The patch did not bind to the CEC device." "补丁未绑定 CEC 设备。"
    cat /proc/sys/kernel/random/boot_id > "$D/last-good"
    if [[ $mode == persistent ]]; then arm persistent; fi
    restore=0
    say "Fremont CEC $VER loaded and bound in $mode mode." "Fremont CEC $VER 已加载并绑定，模式 $mode。"
}
confirm() {
    check_host
    if ! owned || ! managed_unit || ! mine || ! bound; then
        die "Patch missing or not bound on this boot." "本次未加载补丁或未绑定设备。"
    fi
    [[ -s $D/last-good && -r /proc/sys/kernel/random/boot_id &&
       $(readval "$D/last-good") == "$(readval /proc/sys/kernel/random/boot_id)" ]] ||
        die "Install a trial and reboot first." "请先按 install 试用并重启。"
    own_links
    check_ko "$D/cros-ec-cec.ko"
    systemctl enable "$UNIT" || die "Could not enable the service." "无法启用开机服务。"
    arm persistent
    say "Confirmed. Future boots will still check the hardware, kernel and module." "已确认。后续启动仍会核对机型、内核及模块。"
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
        rm -f -- "$U" "$D/manage" "$D/service" "$D/cros-ec-cec.ko" "$D/owner" "$D/consumed"
        rmdir -- "$D" || say "Other files in this directory were preserved." "保留目录中的非本包文件。"
        say "Package uninstalled." "已卸载本包。"
    else
        say "Patch disabled. Files retained for a future trial." "已停用补丁，保留文件供重新试用。"
    fi
    systemctl daemon-reload
    say "Stock files are unchanged. Reboot normally to restore the stock driver." "原文件未被修改。请正常重启以恢复原驱动。"
}
status() {
    local running
    running=$(uname -r)
    say "Running kernel $running" "运行内核 $running"
    if mine; then say "Current driver  $VER" "当前驱动  $VER"
    elif original; then say "Current driver  3.9.10 stock" "当前驱动  3.9.10 官方版本"
    else say "Current driver  not loaded or another version" "当前驱动  未加载或其他版本"; fi
    if bound; then say "CEC device bound" "CEC 设备已绑定"; else say "No CEC binding detected" "未检测到 CEC 绑定"; fi
    if owned; then
        case $(readval "$D/armed") in
            trial) say "Next boot  one trial" "下次启动  试用一次";;
            persistent) say "Next boot  patch after checks" "下次启动  校验后启用补丁";;
            *) say "Next boot  stock driver" "下次启动  原驱动";;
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
            check|install|status|confirm|trial|rollback|uninstall|boot|help|--help|-h)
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
        install) declare -F unpack_payload >/dev/null ||
            die "Use install.sh to install, or trial to re-enable." "请通过 install.sh 安装，或用 trial 重新试用。";;
    esac
    [[ $EUID == 0 ]] || die "Run sudo bash $0 $action" "请使用 sudo bash $0 $action"
    exec 9>/run/fremont-cec.lock
    flock -n 9 || die "Another operation is in progress." "另一个操作正在运行。"
    trap on_exit EXIT
    trap 'exit 130' INT TERM HUP
    case "$action" in
        check) check_host;;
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
