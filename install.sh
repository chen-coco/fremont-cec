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
MODHASH=c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af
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

unpack_payload() {
    base64 -d > "$1/manage" <<'PAYLOAD'
IyEvdXNyL2Jpbi9iYXNoCiMgU1BEWC1MaWNlbnNlLUlkZW50aWZpZXI6IEdQTC0yLjAtb3ItbGF0
ZXIKIyBGcmVtb250IEhETUktQ0VDIHJlY292ZXJ5IDEuMS4wLiBOZXZlciB3cml0ZXMgL3Vzciwg
ZmlybXdhcmUgb3IgaW5pdHJhbWZzLgpzZXQgLUVldW8gcGlwZWZhaWwKZXhwb3J0IFBBVEg9L3Vz
ci9iaW46L3Vzci9zYmluOi9iaW46L3NiaW4KdW5zZXQgQ0RQQVRIIEJBU0hfRU5WIEVOVgp1bWFz
ayAwNzcKSz03LjIuMTUtdmFsdmUtc3RhYmxlMy45LTMtMS1uZXB0dW5lLTcyLWcxMTNkMGU3OWYz
YjIKVkVSPTEuMS4wLWZyZW1vbnQKT1JJRz0wMjVhNmRlMmMwNjJmZDQ2ZDE5MDE1ODdlMjU4NDU0
ZGYzMDNjYzVkYjFlNjQ5MzEzZjRlZTIxOGRkNDJkMDI0Ck9SSUdfU1JDPUJCNEU1NTkxN0FBRjU2
RDE2QTA2NDM4Ck1PREhBU0g9YzlkNjkxNDMyNjAyNzVkZGE3ZTI3NjA1ZDc0OTg0NDU5NjAyMGRh
MjBkZDFkZmJmNmRmYTk4ZGYxYmM1YjhhZgpEPS92YXIvbGliL2ZyZW1vbnQtY2VjClVOSVQ9ZnJl
bW9udC1jZWMuc2VydmljZQpVPS9ldGMvc3lzdGVtZC9zeXN0ZW0vJFVOSVQKTElOSz0vZXRjL3N5
c3RlbWQvc3lzdGVtL211bHRpLXVzZXIudGFyZ2V0LndhbnRzLyRVTklUCk09L3N5cy9tb2R1bGUv
Y3Jvc19lY19jZWMKTU9EPWNyb3NfZWNfY2VjClRBRz1mcmVtb250LWNlYy12MQp1aT1lbgpzZWxl
Y3RfbGFuZ3VhZ2UoKSB7CiAgICBsb2NhbCBsb2M9JHtMQ19BTEw6LSR7TENfTUVTU0FHRVM6LSR7
TEFOR1VBR0U6LSR7TEFORzotQ319fX0KICAgIGNhc2UgJHtsb2MsLH0gaW4gemh8emhfKnx6aC0q
fHpoLip8emg6KikgdWk9emgtQ047OyAqKSB1aT1lbjs7IGVzYWMKfQpzYXkoKSB7CiAgICBpZiBb
WyAkdWkgPT0gemgtQ04gXV07IHRoZW4gcHJpbnRmICclc1xuJyAiJDIiOyBlbHNlIHByaW50ZiAn
JXNcbicgIiQxIjsgZmkKfQpkaWUoKSB7IHNheSAiU3RvcHBlZC4gJDEiICLlgZzmraLvvJokMiIg
PiYyOyBleGl0IDE7IH0KdXNhZ2UoKSB7CiAgICBzYXkgIkZyZW1vbnQgSERNSS1DRUMgMS4xLjAg
fCBTdGVhbU9TIDMuOS4xMCB8IHVuc2lnbmVkIHRlc3QgbW9kdWxlIiBcCiAgICAgICAgIkZyZW1v
bnQgSERNSS1DRUMgMS4xLjAgfCBTdGVhbU9TIDMuOS4xMCB8IOacquetvuWQjeeahOWunumqjOao
oeWdlyIKICAgIHNheSAiVXNhZ2UgIHN1ZG8gYmFzaCAkMCBbLS1sYW5nIGVufHpoLUNOXSBbYWN0
aW9uXSIgXAogICAgICAgICLnlKjms5UgIHN1ZG8gYmFzaCAkMCBbLS1sYW5nIGVufHpoLUNOXSBb
5pON5L2cXSIKICAgIHNheSAiY2hlY2sgICAgICBWZXJpZnkgaGFyZHdhcmUsIGtlcm5lbCBhbmQg
c3RvY2sgZHJpdmVyIiAiY2hlY2sgICAgICDmo4Dmn6XmnLrlnovjgIHlhoXmoLjkuI7lrpjmlrnp
qbHliqgiCiAgICBzYXkgImluc3RhbGwgICAgSW5zdGFsbCBmb3Igb25lIGJvb3QsIHRoZW4gcmVi
b290IiAiaW5zdGFsbCAgICDlronmjpLkuIvmrKHlvIDmnLror5XnlKjkuIDmrKHvvIzlrozmiJDl
kI7or7fph43lkK8iCiAgICBzYXkgInN0YXR1cyAgICAgU2hvdyBjdXJyZW50IGFuZCBuZXh0IGJv
b3Qgc3RhdGUiICJzdGF0dXMgICAgIOafpeeci+W9k+WJjeWSjOS4i+asoeWQr+WKqOeKtuaAgSIK
ICAgIHNheSAiY29uZmlybSAgICBLZWVwIGEgdGVzdGVkIHRyaWFsIGFjcm9zcyByZWJvb3RzIiAi
Y29uZmlybSAgICDnoa7orqTkv53nlZnlt7Lor5XnlKjnmoTooaXkuIEiCiAgICBzYXkgInRyaWFs
ICAgICAgU2NoZWR1bGUgYW5vdGhlciBvbmUtYm9vdCB0cmlhbCIgInRyaWFsICAgICAg5YaN5qyh
5a6J5o6S5LiA5qyh6K+V55SoIgogICAgc2F5ICJyb2xsYmFjayAgIERpc2FibGUgYW5kIHJlYm9v
dCB0byBzdG9jaywga2VlcGluZyBmaWxlcyIgInJvbGxiYWNrICAg5YGc55So5bm25L+d55WZ5paH
5Lu277yM6YeN5ZCv5ZCO5L2/55So5a6Y5pa56amx5YqoIgogICAgc2F5ICJ1bmluc3RhbGwgIFJl
bW92ZSBwYWNrYWdlIGZpbGVzLCB0aGVuIHJlYm9vdCIgInVuaW5zdGFsbCAg5Y246L295pys5YyF
77yM5a6M5oiQ5ZCO6K+36YeN5ZCvIgogICAgc2F5ICJBbiB1bmNvbmZpcm1lZCB0cmlhbCByZXR1
cm5zIHRvIHN0b2NrIG9uIHRoZSBmb2xsb3dpbmcgcmVib290LiIgXAogICAgICAgICLor5XnlKjl
kI7kuI3miafooYwgY29uZmlybe+8jOWGjemHjeWQr+S4gOasoeWwhuS9v+eUqOWumOaWuempseWK
qOOAgiIKfQpyZWFkdmFsKCkgeyBpZiBbWyAtciAkMSBdXTsgdGhlbiBjYXQgIiQxIjsgZmk7IH0K
Y2hlY2toYXNoKCkgeyBsb2NhbCBhY3R1YWw7IGFjdHVhbD0kKHNoYTI1NnN1bSAtLSAiJDEiKSB8
fCByZXR1cm4gMTsgW1sgJHthY3R1YWwlJSAqfSA9PSAiJDIiIF1dOyB9Cm93bmVkKCkgewogICAg
W1sgLWQgJEQgJiYgISAtTCAkRCAmJiAkKHN0YXQgLWMgJyV1OiVhJyAiJEQiKSA9PSAwOjcwMCAm
JgogICAgICAgJChyZWFkdmFsICIkRC9vd25lciIpID09ICIkVEFHIiBdXQp9Cm1pbmUoKSB7IFtb
ICQocmVhZHZhbCAiJE0vdmVyc2lvbiIpID09ICIkVkVSIiBdXTsgfQpvcmlnaW5hbCgpIHsgW1sg
JChyZWFkdmFsICIkTS9zcmN2ZXJzaW9uIikgPT0gIiRPUklHX1NSQyIgXV0gJiYgISBtaW5lOyB9
CmJvdW5kKCkgewogICAgbG9jYWwgbm9kZQogICAgZm9yIG5vZGUgaW4gL3N5cy9idXMvY2VjL2Rl
dmljZXMvY2VjWzAtOV0qOyBkbwogICAgICAgIFtbIC1lICRub2RlICYmIC1jIC9kZXYvJHtub2Rl
IyMqL30gXV0gfHwgY29udGludWUKICAgICAgICBbWyAkKHJlYWRsaW5rIC1mICIkbm9kZS8uLi9k
cml2ZXIvbW9kdWxlIiAyPi9kZXYvbnVsbCkgPT0gIiRNIiBdXSAmJiByZXR1cm4gMAogICAgZG9u
ZQogICAgcmV0dXJuIDEKfQpyZWFkeSgpIHsKICAgIGxvY2FsIGkKICAgIGZvciAoKGk9MDtpPDUw
O2krKykpOyBkbwogICAgICAgIGlmICIkMSIgJiYgYm91bmQ7IHRoZW4gcmV0dXJuIDA7IGZpCiAg
ICAgICAgc2xlZXAgMC4xCiAgICBkb25lCiAgICByZXR1cm4gMQp9CmNoZWNrX2hvc3QoKSB7CiAg
ICBsb2NhbCByIGYgY2FwCiAgICByPSQodW5hbWUgLXIpCiAgICBzYXkgIktlcm5lbCAkciIgIuWG
heaguCAkciIKICAgIFtbICQodW5hbWUgLW0pID09IHg4Nl82NCAmJiAkciA9PSAiJEsiIF1dIHx8
IGRpZSAiS2VybmVsIG1pc21hdGNoLiBUaGlzIGJ1aWxkIHJlcXVpcmVzICRLLiIgIuWGheaguOS4
jeWMuemFje+8jOmcgOimgSAkS+OAgiIKICAgIFtbICQocmVhZHZhbCAvc3lzL2NsYXNzL2RtaS9p
ZC9zeXNfdmVuZG9yKSA9PSBWYWx2ZSAmJgogICAgICAgJChyZWFkdmFsIC9zeXMvY2xhc3MvZG1p
L2lkL3Byb2R1Y3RfbmFtZSkgPT0gRnJlbW9udCBdXSB8fCBkaWUgIlRoaXMgZHJpdmVyIHJlcXVp
cmVzIFZhbHZlIEZyZW1vbnQuIiAi5LuF5Yy56YWNIFZhbHZlIEZyZW1vbnTjgIIiCiAgICBbWyAt
ZCAvcnVuL3N5c3RlbWQvc3lzdGVtIF1dIHx8IGRpZSAiU3RlYW1PUyBtdXN0IGJlIHJ1bm5pbmcg
c3lzdGVtZC4iICLpnIDopoHnlLEgc3lzdGVtZCDlkK/liqjnmoQgU3RlYW1PU+OAgiIKICAgIGZv
ciBjYXAgaW4gbW9kaW5mbyBtb2Rwcm9iZSBpbnNtb2Qgcm1tb2Qgc2hhMjU2c3VtIGJhc2U2NCBm
bG9jayBzeW5jIHN5c3RlbWN0bCBta3RlbXAgaW5zdGFsbCBzdGF0IHJlYWRsaW5rIGdyZXA7IGRv
CiAgICAgICAgY29tbWFuZCAtdiAiJGNhcCIgPi9kZXYvbnVsbCB8fCBkaWUgIk1pc3NpbmcgdG9v
bCAkY2FwLiIgIue8uuWwkSAkY2FwIgogICAgZG9uZQogICAgW1sgJChyZWFkdmFsIC9wcm9jL3N5
cy9rZXJuZWwvbW9kdWxlc19kaXNhYmxlZCkgPT0gMCBdXSB8fCBkaWUgIlRoZSBrZXJuZWwgaGFz
IGRpc2FibGVkIG1vZHVsZSBsb2FkaW5nLiIgIuWGheaguOemgeatouWKoOi9veaooeWdl+OAgiIK
ICAgIGNhc2UgJChyZWFkdmFsIC9zeXMvbW9kdWxlL21vZHVsZS9wYXJhbWV0ZXJzL3NpZ19lbmZv
cmNlKSBpbgogICAgICAgIDF8WXx5KSBkaWUgIlRoaXMga2VybmVsIGVuZm9yY2VzIHNpZ25hdHVy
ZXMuIFRoZSBtb2R1bGUgaGFzIG5vIHZlbmRvciBzaWduYXR1cmUuIiAi5YaF5qC45by65Yi26aqM
562+77yM5pys5YyF5rKh5pyJ5Y6C5ZWG562+5ZCN44CCIjs7CiAgICBlc2FjCiAgICBjYXNlICQo
cmVhZHZhbCAvc3lzL2tlcm5lbC9zZWN1cml0eS9sb2NrZG93bikgaW4KICAgICAgICAqIltpbnRl
Z3JpdHldIip8KiJbY29uZmlkZW50aWFsaXR5XSIqKSBkaWUgIktlcm5lbCBsb2NrZG93biBwcmV2
ZW50cyB0aGlzIGluc3RhbGxhdGlvbi4iICLlhoXmoLjplIHlrprmqKHlvI/kuI3mlK/mjIHmnKzl
jIXjgIIiOzsKICAgIGVzYWMKICAgIGNhc2UgIiwkKHJlYWR2YWwgL3N5cy9rZXJuZWwvc2VjdXJp
dHkvbHNtKSwiIGluCiAgICAgICAgKixsb2FkcGluLCopIGRpZSAiTG9hZFBpbiBkZXRlY3RlZC4g
S2VlcGluZyB0aGUgc3RvY2sgZHJpdmVyLiIgIuajgOa1i+WIsCBMb2FkUGlu77yM5L+d55WZ5Y6f
6amx5Yqo44CCIjs7CiAgICBlc2FjCiAgICBmPSQobW9kaW5mbyAtbiAiJE1PRCIpIHx8IGRpZSAi
U3RvY2sgbW9kdWxlIG5vdCBmb3VuZC4iICLmnKrmib7liLDlrpjmlrnmqKHlnZfjgIIiCiAgICBb
WyAiJGYiIC1lZiAiL3Vzci9saWIvbW9kdWxlcy8kSy9rZXJuZWwvZHJpdmVycy9tZWRpYS9jZWMv
cGxhdGZvcm0vY3Jvcy1lYy9jcm9zLWVjLWNlYy5rby56c3QiIF1dIHx8CiAgICAgICAgZGllICJV
bmV4cGVjdGVkIHN0b2NrIG1vZHVsZSBsb2NhdGlvbiBvciBhbm90aGVyIHJlcGxhY2VtZW50IGlz
IGluc3RhbGxlZC4iICLljp/pqbHliqjot6/lvoTlvILluLjmiJblt7LmnInlhbbku5bmm7/ku6Pp
qbHliqjjgIIiCiAgICBjaGVja2hhc2ggIiRmIiAiJE9SSUciIHx8IGRpZSAiU3RvY2sgZHJpdmVy
IGNoZWNrc3VtIGRpZmZlcnMgZnJvbSB0aGUgdGFyZ2V0IFN0ZWFtT1MgMy45LjEwIHBhY2thZ2Uu
IiAi5Y6f6amx5Yqo5paH5Lu25LiOIDMuOS4xMCDnqLPlrprljIXkuI3nrKbjgIIiCiAgICBzYXkg
IkhhcmR3YXJlIGFuZCBzdG9jayBkcml2ZXIgdmVyaWZpZWQuIiAi5py65Z6L5Y+K5Y6f6amx5Yqo
5qCh6aqM6YCa6L+H44CCIgp9CmNoZWNrX2tvKCkgewogICAgY2hlY2toYXNoICIkMSIgIiRNT0RI
QVNIIiB8fCBkaWUgIlBhdGNoIG1vZHVsZSBjaGVja3N1bSBtaXNtYXRjaC4iICLooaXkuIHmqKHl
nZfmoKHpqozkuI3pgJrov4fjgIIiCiAgICBbWyAkKG1vZGluZm8gLUYgbmFtZSAiJDEiKSA9PSAi
JE1PRCIgJiYKICAgICAgICQobW9kaW5mbyAtRiB2ZXJzaW9uICIkMSIpID09ICIkVkVSIiAmJgog
ICAgICAgJChtb2RpbmZvIC1GIHZlcm1hZ2ljICIkMSIpID09ICIkKG1vZGluZm8gLUYgdmVybWFn
aWMgIiRNT0QiKSIgXV0gfHwKICAgICAgICBkaWUgIk1vZHVsZSBuYW1lLCB2ZXJzaW9uIG9yIHZl
cm1hZ2ljIG1pc21hdGNoLiIgIuaooeWdl+WQjeensOOAgeeJiOacrOaIliB2ZXJtYWdpYyDkuI3n
rKbjgIIiCn0KbWFuYWdlZF91bml0KCkgewogICAgW1sgISAtTCAkVSAmJiAtZiAkVSBdXSAmJiBn
cmVwIC1xeEYgIiMgJFRBRyIgIiRVIgp9Cm93bl9saW5rcygpIHsKICAgIGlmIFtbIC1lICRVIHx8
IC1MICRVIF1dOyB0aGVuIG1hbmFnZWRfdW5pdCB8fCBkaWUgIkFub3RoZXIgc2VydmljZSBvd25z
IHRoaXMgdW5pdCBmaWxlLiIgIuWQjOWQjeacjeWKoeS4jeWxnuS6juacrOWMheOAgiI7IGZpCiAg
ICBpZiBbWyAtZSAkTElOSyB8fCAtTCAkTElOSyBdXTsgdGhlbgogICAgICAgIFtbIC1MICRMSU5L
ICYmICQocmVhZGxpbmsgLW0gIiRMSU5LIikgPT0gIiRVIiBdXSB8fCBkaWUgIkFub3RoZXIgc2Vy
dmljZSBvd25zIHRoaXMgc3RhcnR1cCBsaW5rLiIgIuWQjOWQjeWQr+WKqOmhueS4jeWxnuS6juac
rOWMheOAgiIKICAgIGZpCn0KYXJtKCkgewogICAgIyBBIGZhaWxlZCBzeW5jIG11c3Qgbm90IGxl
YXZlIGEgbmV3IHRyaWFsIG9yIHBlcnNpc3RlbnQgYm9vdCBzY2hlZHVsZWQuCiAgICBwcmludGYg
JyVzXG4nICIkMSIgPiAiJEQvbmV3LXN0YXRlIgogICAgbXYgLWZUICIkRC9uZXctc3RhdGUiICIk
RC9hcm1lZCIKICAgIGlmICEgc3luYyAtZiAiJEQiOyB0aGVuCiAgICAgICAgcm0gLWYgLS0gIiRE
L2FybWVkIgogICAgICAgIGRpZSAiQ291bGQgbm90IHNhdmUgdGhlIGJvb3QgbW9kZS4gUGF0Y2gg
ZGlzYWJsZWQuIiAi5peg5rOV5L+d5a2Y5byA5py654q25oCB77yM5bey5YGc55So6KGl5LiB44CC
IgogICAgZmkKfQpzdGFnZT0KbmV3ZGlyPTAKbmV3dW5pdD0wCnJlc3RvcmU9MApvbl9leGl0KCkg
ewogICAgbG9jYWwgcmM9JD8KICAgIHRyYXAgLSBFWElUIElOVCBURVJNIEhVUAogICAgc2V0ICtl
CiAgICBpZiAoKHJlc3RvcmUpKTsgdGhlbgogICAgICAgIHNheSAiVGhlIHBhdGNoIGRpZCBub3Qg
bG9hZCBvciBiaW5kLiBUcnlpbmcgdG8gcmVzdG9yZSB0aGUgc3RvY2sgZHJpdmVyLiIgIuihpeS4
geacquWujOaIkOWKoOi9veaIlue7keWumu+8jOato+WcqOaBouWkjeWOn+mpseWKqOOAgiIgPiYy
CiAgICAgICAgaWYgbWluZTsgdGhlbiBybW1vZCAiJE1PRCI7IGZpCiAgICAgICAgaWYgW1sgISAt
ZCAkTSBdXTsgdGhlbiBtb2Rwcm9iZSAiJE1PRCI7IGZpCiAgICAgICAgaWYgcmVhZHkgb3JpZ2lu
YWw7IHRoZW4KICAgICAgICAgICAgc2F5ICJTdG9jayBkcml2ZXIgcmVzdG9yZWQuIiAi5Y6f6amx
5Yqo5bey5oGi5aSN44CCIgogICAgICAgIGVsc2UKICAgICAgICAgICAgc2F5ICJDb3VsZCBub3Qg
dmVyaWZ5IHJlc3RvcmF0aW9uLiBSZWJvb3QgdG8gc2tpcCB0aGUgcGF0Y2ggb24gdGhlIG5leHQg
Ym9vdC4iICLmnKrnoa7orqTmgaLlpI3jgILor7fph43lkK/vvIzkuIvkuIDmrKHlkK/liqjkuI3k
vJrlho3lsJ3or5XooaXkuIHjgIIiID4mMgogICAgICAgIGZpCiAgICBmaQogICAgaWYgW1sgLW4g
JHN0YWdlIF1dOyB0aGVuCiAgICAgICAgcm0gLWYgLS0gIiRzdGFnZSIve293bmVyLG1hbmFnZSxj
cm9zLWVjLWNlYy5rbyxzZXJ2aWNlfQogICAgICAgIHJtZGlyIC0tICIkc3RhZ2UiIDI+L2Rldi9u
dWxsCiAgICBmaQogICAgaWYgKChuZXdkaXIpKTsgdGhlbgogICAgICAgIHJtIC1mIC0tICIkRCIv
e2FybWVkLG5ldy1zdGF0ZX0KICAgICAgICBpZiAoKG5ld3VuaXQpKSAmJiBtYW5hZ2VkX3VuaXQ7
IHRoZW4KICAgICAgICAgICAgaWYgW1sgLUwgJExJTksgJiYgJChyZWFkbGluayAtbSAiJExJTksi
KSA9PSAiJFUiIF1dOyB0aGVuIHJtIC1mIC0tICIkTElOSyI7IGZpCiAgICAgICAgICAgIHJtIC1m
IC0tICIkVSIKICAgICAgICAgICAgc3lzdGVtY3RsIGRhZW1vbi1yZWxvYWQKICAgICAgICBmaQog
ICAgICAgIHJtIC1mIC0tICIkRCIve293bmVyLG1hbmFnZSxjcm9zLWVjLWNlYy5rbyxzZXJ2aWNl
fQogICAgICAgIHJtZGlyIC0tICIkRCIgMj4vZGV2L251bGwKICAgIGZpCiAgICBleGl0ICIkcmMi
Cn0KdHJpYWwoKSB7CiAgICBjaGVja19ob3N0CiAgICBvd25lZCB8fCBkaWUgIkludmFsaWQgaW5z
dGFsbGF0aW9uIGRpcmVjdG9yeS4iICLlronoo4Xnm67lvZXmoKHpqozlpLHotKXjgIIiCiAgICBv
d25fbGlua3MKICAgIG1hbmFnZWRfdW5pdCB8fCBkaWUgIlNlcnZpY2UgZmlsZSBtaXNzaW5nLiIg
IuacjeWKoeaWh+S7tue8uuWkseOAgiIKICAgIGNoZWNrX2tvICIkRC9jcm9zLWVjLWNlYy5rbyIK
ICAgIHN5c3RlbWN0bCBlbmFibGUgIiRVTklUIiB8fCBkaWUgIkNvdWxkIG5vdCBlbmFibGUgdGhl
IHNlcnZpY2UuIiAi5peg5rOV5ZCv55So5byA5py65pyN5Yqh44CCIgogICAgYXJtIHRyaWFsCiAg
ICBzYXkgIk9uZSB0cmlhbCBpcyBzY2hlZHVsZWQgZm9yIHRoZSBuZXh0IGJvb3QuIFJlYm9vdCBu
b3JtYWxseS4iICLlt7LlronmjpLkuIvmrKHlkK/liqjor5XnlKjkuIDmrKHjgILor7fmraPluLjp
h43lkK/jgIIiCiAgICBzYXkgIkFmdGVyIHRlc3RpbmcsIHJ1biBzdWRvIGJhc2ggJEQvbWFuYWdl
IGNvbmZpcm0gdG8ga2VlcCBpdC4gT3RoZXJ3aXNlIHJlYm9vdCBhZ2FpbiB0byByZXR1cm4gdG8g
dGhlIHN0b2NrIGRyaXZlci4iICLor5XnlKjmraPluLjlkI7ov5DooYwgc3VkbyBiYXNoICREL21h
bmFnZSBjb25maXJtIOOAguacquehruiupOaXtuWGjeasoemHjeWQr+iHquWKqOWbnuWIsOWOn+mp
seWKqOOAgiIKfQppbnN0YWxsX3BhY2soKSB7CiAgICBjaGVja19ob3N0CiAgICBpZiBvd25lZDsg
dGhlbgogICAgICAgIGNoZWNraGFzaCAiJEQvY3Jvcy1lYy1jZWMua28iICIkTU9ESEFTSCIgfHwK
ICAgICAgICAgICAgZGllICJEaWZmZXJlbnQgYnVpbGQgb3IgaW52YWxpZCBtb2R1bGUuIE5vdGhp
bmcgb3ZlcndyaXR0ZW4uIFVuaW5zdGFsbCB0aGUgb2xkIHZlcnNpb24sIHJlYm9vdCBpbnRvIHRo
ZSBzdG9jayBkcml2ZXIgYW5kIHRyeSBhZ2Fpbi4iICLlt7LmnInlhbbku5bniYjmnKzmiJbmqKHl
nZfmoKHpqozlvILluLjvvIzmnKropobnm5bjgILljYfnuqfliY3lhYjnlKjljp/lronoo4XljIXl
jbjovb3vvIzph43lkK/mgaLlpI3lrpjmlrnpqbHliqjlkI7lho3lronoo4XjgIIiCiAgICAgICAg
W1sgISAtZSAkRC9hcm1lZCBdXSB8fCBkaWUgIkEgdHJpYWwgaXMgYWxyZWFkeSBzY2hlZHVsZWQg
b3IgcGVyc2lzdGVudCBtb2RlIGlzIGVuYWJsZWQuIFVzZSBzdGF0dXMgdG8gaW5zcGVjdCBpdC4i
ICLlt7LlronmjpLor5XnlKjmiJblt7LlkK/nlKjjgILlj6/nlKggc3RhdHVzIOafpeeci+OAgiIK
ICAgICAgICB0cmlhbAogICAgICAgIHJldHVybgogICAgZmkKICAgIFtbICEgLWUgJEQgJiYgISAt
TCAkRCAmJiAhIC1lICRVICYmICEgLUwgJFUgJiYgISAtZSAkTElOSyAmJiAhIC1MICRMSU5LIF1d
IHx8CiAgICAgICAgZGllICJBIGZpbGUgd2l0aCB0aGlzIG5hbWUgYWxyZWFkeSBleGlzdHMuIE5v
dGhpbmcgb3ZlcndyaXR0ZW4uIiAi5bey5pyJ5ZCM5ZCN5paH5Lu277yM5pyq6KaG55uW44CCIgog
ICAgaWYgISBvcmlnaW5hbCB8fCAhIGJvdW5kOyB0aGVuCiAgICAgICAgZGllICJDb3VsZCBub3Qg
dmVyaWZ5IGEgYm91bmQgc3RvY2sgQ0VDIGRldmljZS4gUmVib290IHdpdGggdGhlIHN0b2NrIGRy
aXZlciBhbmQgY2hlY2sgYWdhaW4uIiAi5pyq5qOA5rWL5Yiw5q2j5bi457uR5a6a55qE5a6Y5pa5
IENFQyDorr7lpIfjgILor7flhYjlnKjljp/ns7vnu5/ph43lkK/mo4Dmn6XjgIIiCiAgICBmaQog
ICAgc3RhZ2U9JChta3RlbXAgLWQgL3Zhci9saWIvLmZyZW1vbnQtY2VjLlhYWFhYWFhYKQogICAg
cHJpbnRmICclc1xuJyAiJFRBRyIgPiAiJHN0YWdlL293bmVyIgogICAgdW5wYWNrX3BheWxvYWQg
IiRzdGFnZSIKICAgIGNoZWNrX2tvICIkc3RhZ2UvY3Jvcy1lYy1jZWMua28iCiAgICBjaG1vZCA3
MDAgIiRzdGFnZS9tYW5hZ2UiCiAgICBjaG1vZCA2MDAgIiRzdGFnZS9jcm9zLWVjLWNlYy5rbyIK
ICAgIG12IC1UICIkc3RhZ2UiICIkRCIKICAgIHN0YWdlPQogICAgbmV3ZGlyPTEKICAgIG5ld3Vu
aXQ9MQogICAgaW5zdGFsbCAtbSAwNjQ0ICIkRC9zZXJ2aWNlIiAiJFUiCiAgICBzeXN0ZW1jdGwg
ZGFlbW9uLXJlbG9hZCB8fCBkaWUgIkNvdWxkIG5vdCByZWxvYWQgc3lzdGVtZC4iICLml6Dms5Xp
h43mlrDliqDovb0gc3lzdGVtZCDphY3nva7jgIIiCiAgICB0cmlhbAogICAgbmV3ZGlyPTAKICAg
IG5ld3VuaXQ9MAp9CmJvb3QoKSB7CiAgICBvd25lZCB8fCBkaWUgIlVucmVjb2duaXplZCBpbnN0
YWxsYXRpb24gZGlyZWN0b3J5LiIgIuaXoOazleivhuWIq+WuieijheebruW9leOAgiIKICAgIFtb
IC1mICREL2FybWVkIF1dIHx8IHJldHVybiAwCiAgICBsb2NhbCBtb2RlCiAgICBtb2RlPSQocmVh
ZHZhbCAiJEQvYXJtZWQiKQogICAgbXYgLWZUICIkRC9hcm1lZCIgIiREL2NvbnN1bWVkIgogICAg
c3luYyAtZiAiJEQiCiAgICBbWyAkbW9kZSA9PSB0cmlhbCB8fCAkbW9kZSA9PSBwZXJzaXN0ZW50
IF1dIHx8IGRpZSAiSW52YWxpZCBib290IG1vZGUuIiAi5ZCv5Yqo54q25oCB5peg5pWI44CCIgog
ICAgY2hlY2tfaG9zdAogICAgY2hlY2tfa28gIiREL2Nyb3MtZWMtY2VjLmtvIgogICAgaWYgc3lz
dGVtY3RsIGlzLWFjdGl2ZSAtLXF1aWV0IHN5c3RlbWQtdXNlci1zZXNzaW9ucy5zZXJ2aWNlOyB0
aGVuCiAgICAgICAgZGllICJVc2VyIHNlc3Npb25zIGFyZSBhbHJlYWR5IG9wZW4uIFJlZnVzaW5n
IGEgbGl2ZSBzd2l0Y2guIiAi55So5oi35Lya6K+d5bey5byA5pS+77yM5ouS57ud54Ot5YiH5o2i
44CCIgogICAgZmkKICAgIGlmIFtbICEgLWQgJE0gXV07IHRoZW4gbW9kcHJvYmUgIiRNT0QiOyBm
aQogICAgcmVhZHkgb3JpZ2luYWwgfHwgZGllICJUaGUgc3RvY2sgZHJpdmVyIGRpZCBub3QgZmlu
aXNoIGJpbmRpbmcuIFNraXBwaW5nIHRoZSBzd2l0Y2guIiAi5Y6f6amx5Yqo5bCa5pyq5a6M5oiQ
6K6+5aSH57uR5a6a77yM5pys5qyh5LiN5YiH5o2i44CCIgogICAgW1sgJChyZWFkdmFsICIkTS9y
ZWZjbnQiKSA9PSAwIF1dIHx8IGRpZSAiQ0VDIGRldmljZSBpbiB1c2UuIFNraXBwaW5nIHRoZSBz
d2l0Y2guIiAi6K6+5aSH5bey6KKr5Y2g55So77yM5pys5qyh5LiN5YiH5o2i44CCIgogICAgcmVz
dG9yZT0xCiAgICBybW1vZCAiJE1PRCIgfHwgZGllICJTdG9jayBkcml2ZXIgYnVzeS4gTm8gZm9y
Y2VkIHVubG9hZCBhdHRlbXB0ZWQuIiAi5Y6f6amx5Yqo5q2j6KKr5L2/55So77yM5pyq5by65Yi2
5Y246L2944CCIgogICAgaW5zbW9kICIkRC9jcm9zLWVjLWNlYy5rbyIgfHwgZGllICJGYWlsZWQg
dG8gbG9hZCB0aGUgcGF0Y2guIiAi5Yqg6L296KGl5LiB5aSx6LSl44CCIgogICAgcmVhZHkgbWlu
ZSB8fCBkaWUgIlRoZSBwYXRjaCBkaWQgbm90IGJpbmQgdG8gdGhlIENFQyBkZXZpY2UuIiAi6KGl
5LiB5pyq57uR5a6aIENFQyDorr7lpIfjgIIiCiAgICBjYXQgL3Byb2Mvc3lzL2tlcm5lbC9yYW5k
b20vYm9vdF9pZCA+ICIkRC9sYXN0LWdvb2QiCiAgICBpZiBbWyAkbW9kZSA9PSBwZXJzaXN0ZW50
IF1dOyB0aGVuIGFybSBwZXJzaXN0ZW50OyBmaQogICAgcmVzdG9yZT0wCiAgICBzYXkgIkZyZW1v
bnQgQ0VDICRWRVIgbG9hZGVkIGFuZCBib3VuZCBpbiAkbW9kZSBtb2RlLiIgIkZyZW1vbnQgQ0VD
ICRWRVIg5bey5Yqg6L295bm257uR5a6a77yM5qih5byPICRtb2Rl44CCIgp9CmNvbmZpcm0oKSB7
CiAgICBjaGVja19ob3N0CiAgICBpZiAhIG93bmVkIHx8ICEgbWFuYWdlZF91bml0IHx8ICEgbWlu
ZSB8fCAhIGJvdW5kOyB0aGVuCiAgICAgICAgZGllICJQYXRjaCBtaXNzaW5nIG9yIG5vdCBib3Vu
ZCBvbiB0aGlzIGJvb3QuIiAi5pys5qyh5pyq5Yqg6L296KGl5LiB5oiW5pyq57uR5a6a6K6+5aSH
44CCIgogICAgZmkKICAgIFtbIC1zICREL2xhc3QtZ29vZCAmJiAtciAvcHJvYy9zeXMva2VybmVs
L3JhbmRvbS9ib290X2lkICYmCiAgICAgICAkKHJlYWR2YWwgIiREL2xhc3QtZ29vZCIpID09ICIk
KHJlYWR2YWwgL3Byb2Mvc3lzL2tlcm5lbC9yYW5kb20vYm9vdF9pZCkiIF1dIHx8CiAgICAgICAg
ZGllICJJbnN0YWxsIGEgdHJpYWwgYW5kIHJlYm9vdCBmaXJzdC4iICLor7flhYjmjIkgaW5zdGFs
bCDor5XnlKjlubbph43lkK/jgIIiCiAgICBvd25fbGlua3MKICAgIGNoZWNrX2tvICIkRC9jcm9z
LWVjLWNlYy5rbyIKICAgIHN5c3RlbWN0bCBlbmFibGUgIiRVTklUIiB8fCBkaWUgIkNvdWxkIG5v
dCBlbmFibGUgdGhlIHNlcnZpY2UuIiAi5peg5rOV5ZCv55So5byA5py65pyN5Yqh44CCIgogICAg
YXJtIHBlcnNpc3RlbnQKICAgIHNheSAiQ29uZmlybWVkLiBGdXR1cmUgYm9vdHMgd2lsbCBzdGls
bCBjaGVjayB0aGUgaGFyZHdhcmUsIGtlcm5lbCBhbmQgbW9kdWxlLiIgIuW3suehruiupOOAguWQ
jue7reWQr+WKqOS7jeS8muaguOWvueacuuWei+OAgeWGheaguOWPiuaooeWdl+OAgiIKfQpyZXZl
cnQoKSB7CiAgICBpZiBbWyAhIC1lICREICYmICEgLUwgJEQgJiYgISAtZSAkVSAmJiAhIC1MICRV
ICYmICEgLWUgJExJTksgJiYgISAtTCAkTElOSyBdXTsgdGhlbgogICAgICAgIHNheSAiUGFja2Fn
ZSBhYnNlbnQuIElmIHRoZSBwYXRjaCBpcyBjdXJyZW50bHkgbG9hZGVkLCByZWJvb3QgdG8gcmVz
dG9yZSB0aGUgc3RvY2sgZHJpdmVyLiIgIuacquWuieijheOAguiLpeacrOasoeW3suWKoOi9veih
peS4ge+8jOmHjeWQr+WQjuWbnuWIsOWOn+mpseWKqOOAgiIKICAgICAgICByZXR1cm4KICAgIGZp
CiAgICBvd25lZCB8fCBkaWUgIkludmFsaWQgb3duZXJzaGlwIG1hcmtlci4gTm8gZmlsZXMgcmVt
b3ZlZC4iICLnm67lvZXmoIforrDlvILluLjvvIzmnKrliKDpmaTku7vkvZXmlofku7bjgIIiCiAg
ICBvd25fbGlua3MKICAgIHJtIC1mIC0tICIkRC9hcm1lZCIgIiREL25ldy1zdGF0ZSIgIiREL2xh
c3QtZ29vZCIKICAgIGlmIFtbIC1MICRMSU5LIF1dOyB0aGVuIHJtIC1mIC0tICIkTElOSyI7IGZp
CiAgICBpZiBbWyAkMSA9PSB1bmluc3RhbGwgXV07IHRoZW4KICAgICAgICBybSAtZiAtLSAiJFUi
ICIkRC9tYW5hZ2UiICIkRC9zZXJ2aWNlIiAiJEQvY3Jvcy1lYy1jZWMua28iICIkRC9vd25lciIg
IiREL2NvbnN1bWVkIgogICAgICAgIHJtZGlyIC0tICIkRCIgfHwgc2F5ICJPdGhlciBmaWxlcyBp
biB0aGlzIGRpcmVjdG9yeSB3ZXJlIHByZXNlcnZlZC4iICLkv53nlZnnm67lvZXkuK3nmoTpnZ7m
nKzljIXmlofku7bjgIIiCiAgICAgICAgc2F5ICJQYWNrYWdlIHVuaW5zdGFsbGVkLiIgIuW3suWN
uOi9veacrOWMheOAgiIKICAgIGVsc2UKICAgICAgICBzYXkgIlBhdGNoIGRpc2FibGVkLiBGaWxl
cyByZXRhaW5lZCBmb3IgYSBmdXR1cmUgdHJpYWwuIiAi5bey5YGc55So6KGl5LiB77yM5L+d55WZ
5paH5Lu25L6b6YeN5paw6K+V55So44CCIgogICAgZmkKICAgIHN5c3RlbWN0bCBkYWVtb24tcmVs
b2FkCiAgICBzYXkgIlN0b2NrIGZpbGVzIGFyZSB1bmNoYW5nZWQuIFJlYm9vdCBub3JtYWxseSB0
byByZXN0b3JlIHRoZSBzdG9jayBkcml2ZXIuIiAi5Y6f5paH5Lu25pyq6KKr5L+u5pS544CC6K+3
5q2j5bi46YeN5ZCv5Lul5oGi5aSN5Y6f6amx5Yqo44CCIgp9CnN0YXR1cygpIHsKICAgIGxvY2Fs
IHJ1bm5pbmcKICAgIHJ1bm5pbmc9JCh1bmFtZSAtcikKICAgIHNheSAiUnVubmluZyBrZXJuZWwg
JHJ1bm5pbmciICLov5DooYzlhoXmoLggJHJ1bm5pbmciCiAgICBpZiBtaW5lOyB0aGVuIHNheSAi
Q3VycmVudCBkcml2ZXIgICRWRVIiICLlvZPliY3pqbHliqggICRWRVIiCiAgICBlbGlmIG9yaWdp
bmFsOyB0aGVuIHNheSAiQ3VycmVudCBkcml2ZXIgIDMuOS4xMCBzdG9jayIgIuW9k+WJjempseWK
qCAgMy45LjEwIOWumOaWueeJiOacrCIKICAgIGVsc2Ugc2F5ICJDdXJyZW50IGRyaXZlciAgbm90
IGxvYWRlZCBvciBhbm90aGVyIHZlcnNpb24iICLlvZPliY3pqbHliqggIOacquWKoOi9veaIluWF
tuS7lueJiOacrCI7IGZpCiAgICBpZiBib3VuZDsgdGhlbiBzYXkgIkNFQyBkZXZpY2UgYm91bmQi
ICJDRUMg6K6+5aSH5bey57uR5a6aIjsgZWxzZSBzYXkgIk5vIENFQyBiaW5kaW5nIGRldGVjdGVk
IiAi5pyq5qOA5rWL5YiwIENFQyDnu5HlrpoiOyBmaQogICAgaWYgb3duZWQ7IHRoZW4KICAgICAg
ICBjYXNlICQocmVhZHZhbCAiJEQvYXJtZWQiKSBpbgogICAgICAgICAgICB0cmlhbCkgc2F5ICJO
ZXh0IGJvb3QgIG9uZSB0cmlhbCIgIuS4i+asoeWQr+WKqCAg6K+V55So5LiA5qyhIjs7CiAgICAg
ICAgICAgIHBlcnNpc3RlbnQpIHNheSAiTmV4dCBib290ICBwYXRjaCBhZnRlciBjaGVja3MiICLk
uIvmrKHlkK/liqggIOagoemqjOWQjuWQr+eUqOihpeS4gSI7OwogICAgICAgICAgICAqKSBzYXkg
Ik5leHQgYm9vdCAgc3RvY2sgZHJpdmVyIiAi5LiL5qyh5ZCv5YqoICDljp/pqbHliqgiOzsKICAg
ICAgICBlc2FjCiAgICBlbHNlIHNheSAiUGFja2FnZSBub3QgaW5zdGFsbGVkLiIgIuacrOWMheac
quWuieijhSI7IGZpCn0KbWFpbigpIHsKICAgIGxvY2FsIGFjdGlvbj0nJyBsYW5nPScnIGFyZwog
ICAgc2VsZWN0X2xhbmd1YWdlCiAgICB3aGlsZSAoKCAkIyApKTsgZG8KICAgICAgICBhcmc9JDEK
ICAgICAgICBzaGlmdAogICAgICAgIGNhc2UgIiRhcmciIGluCiAgICAgICAgICAgIC0tbGFuZ3wt
LWxhbmc9KikKICAgICAgICAgICAgICAgIFtbIC16ICRsYW5nIF1dIHx8IGRpZSAiVXNlIC0tbGFu
ZyBvbmx5IG9uY2UuIiAiLS1sYW5nIOWPquWPr+aMh+WumuS4gOasoeOAgiIKICAgICAgICAgICAg
ICAgIGlmIFtbICRhcmcgPT0gLS1sYW5nIF1dOyB0aGVuCiAgICAgICAgICAgICAgICAgICAgKCgg
JCMgKSkgfHwgZGllICJVc2UgLS1sYW5nIGVuIG9yIC0tbGFuZyB6aC1DTi4iICLor7fkvb/nlKgg
LS1sYW5nIGVuIOaIliAtLWxhbmcgemgtQ07jgIIiCiAgICAgICAgICAgICAgICAgICAgbGFuZz0k
MQogICAgICAgICAgICAgICAgICAgIHNoaWZ0CiAgICAgICAgICAgICAgICBlbHNlCiAgICAgICAg
ICAgICAgICAgICAgbGFuZz0ke2FyZyMtLWxhbmc9fQogICAgICAgICAgICAgICAgZmkKICAgICAg
ICAgICAgICAgIGNhc2UgIiR7bGFuZywsfSIgaW4KICAgICAgICAgICAgICAgICAgICB6aHx6aC1j
bnx6aF9jbikgdWk9emgtQ047OwogICAgICAgICAgICAgICAgICAgIGVufGVuLXVzfGVuX3VzKSB1
aT1lbjs7CiAgICAgICAgICAgICAgICAgICAgKikgZGllICJVc2UgLS1sYW5nIGVuIG9yIC0tbGFu
ZyB6aC1DTi4iICLor7fkvb/nlKggLS1sYW5nIGVuIOaIliAtLWxhbmcgemgtQ07jgIIiOzsKICAg
ICAgICAgICAgICAgIGVzYWMKICAgICAgICAgICAgICAgIDs7CiAgICAgICAgICAgIGNoZWNrfGlu
c3RhbGx8c3RhdHVzfGNvbmZpcm18dHJpYWx8cm9sbGJhY2t8dW5pbnN0YWxsfGJvb3R8aGVscHwt
LWhlbHB8LWgpCiAgICAgICAgICAgICAgICBbWyAteiAkYWN0aW9uIF1dIHx8IGRpZSAiUHJvdmlk
ZSBleGFjdGx5IG9uZSBhY3Rpb24uIiAi5LiA5qyh5Y+q6IO95oyH5a6a5LiA5Liq5pON5L2c44CC
IgogICAgICAgICAgICAgICAgYWN0aW9uPSRhcmcKICAgICAgICAgICAgICAgIDs7CiAgICAgICAg
ICAgICopIGRpZSAiVW5rbm93biBhcmd1bWVudC4gU2VlIC0taGVscC4iICLml6Dms5Xor4bliKvl
j4LmlbDvvIzor7fmn6XnnIsgLS1oZWxw44CCIjs7CiAgICAgICAgZXNhYwogICAgZG9uZQogICAg
aWYgW1sgLXogJGFjdGlvbiBdXTsgdGhlbgogICAgICAgIGlmIGRlY2xhcmUgLUYgdW5wYWNrX3Bh
eWxvYWQgPi9kZXYvbnVsbDsgdGhlbiBhY3Rpb249aW5zdGFsbDsgZWxzZSBhY3Rpb249c3RhdHVz
OyBmaQogICAgZmkKICAgIGNhc2UgIiRhY3Rpb24iIGluCiAgICAgICAgaGVscHwtLWhlbHB8LWgp
IHVzYWdlOyByZXR1cm4gMDs7CiAgICAgICAgaW5zdGFsbCkgZGVjbGFyZSAtRiB1bnBhY2tfcGF5
bG9hZCA+L2Rldi9udWxsIHx8CiAgICAgICAgICAgIGRpZSAiVXNlIGluc3RhbGwuc2ggdG8gaW5z
dGFsbCwgb3IgdHJpYWwgdG8gcmUtZW5hYmxlLiIgIuivt+mAmui/hyBpbnN0YWxsLnNoIOWuieij
he+8jOaIlueUqCB0cmlhbCDph43mlrDor5XnlKjjgIIiOzsKICAgIGVzYWMKICAgIFtbICRFVUlE
ID09IDAgXV0gfHwgZGllICJSdW4gc3VkbyBiYXNoICQwICRhY3Rpb24iICLor7fkvb/nlKggc3Vk
byBiYXNoICQwICRhY3Rpb24iCiAgICBleGVjIDk+L3J1bi9mcmVtb250LWNlYy5sb2NrCiAgICBm
bG9jayAtbiA5IHx8IGRpZSAiQW5vdGhlciBvcGVyYXRpb24gaXMgaW4gcHJvZ3Jlc3MuIiAi5Y+m
5LiA5Liq5pON5L2c5q2j5Zyo6L+Q6KGM44CCIgogICAgdHJhcCBvbl9leGl0IEVYSVQKICAgIHRy
YXAgJ2V4aXQgMTMwJyBJTlQgVEVSTSBIVVAKICAgIGNhc2UgIiRhY3Rpb24iIGluCiAgICAgICAg
Y2hlY2spIGNoZWNrX2hvc3Q7OwogICAgICAgIHN0YXR1cykgc3RhdHVzOzsKICAgICAgICBpbnN0
YWxsKQogICAgICAgICAgICBzYXkgIlVuc2lnbmVkIGV4cGVyaW1lbnRhbCBtb2R1bGUuIFN0b2Nr
IGZpbGVzIHN0YXkgaW4gcGxhY2UuIFJlYm9vdCB0byBzdGFydCB0aGUgdHJpYWwuIiBcCiAgICAg
ICAgICAgICAgICAi5pys5YyF5Li65pyq562+5ZCN55qE5a6e6aqM5qih5Z2X44CC5bCG5L+d55WZ
5a6Y5pa55paH5Lu277yM5a6J6KOF5ZCO6YeN5ZCv5byA5aeL6K+V55So44CCIgogICAgICAgICAg
ICBpbnN0YWxsX3BhY2s7OwogICAgICAgIHRyaWFsKSB0cmlhbDs7CiAgICAgICAgY29uZmlybSkg
Y29uZmlybTs7CiAgICAgICAgcm9sbGJhY2t8dW5pbnN0YWxsKSByZXZlcnQgIiRhY3Rpb24iOzsK
ICAgICAgICBib290KSBbWyAkMCA9PSAiJEQvbWFuYWdlIiAmJiAtbiAke0lOVk9DQVRJT05fSUQ6
LX0gXV0gfHwgZGllICJSZXNlcnZlZCBmb3IgdGhlIGJvb3Qgc2VydmljZS4iICLku4XpmZDlvIDm
nLrmnI3liqHjgIIiOyBib290OzsKICAgICAgICAqKSBkaWUgIkF2YWlsYWJsZSBhY3Rpb25zIGFy
ZSBjaGVjayAvIGluc3RhbGwgLyBzdGF0dXMgLyBjb25maXJtIC8gdHJpYWwgLyByb2xsYmFjayAv
IHVuaW5zdGFsbC4iICLlj6/nlKjmk43kvZwgY2hlY2sgLyBpbnN0YWxsIC8gc3RhdHVzIC8gY29u
ZmlybSAvIHRyaWFsIC8gcm9sbGJhY2sgLyB1bmluc3RhbGwiOzsKICAgIGVzYWMKfQoKbWFpbiAi
JEAiCg==
PAYLOAD
    checkhash "$1/manage" 70f2374c1e4e773fca2c4be83eb3f0ff544563409d59cc014a80e0bdf22a7922 || die "Invalid payload manage." "内嵌文件 manage 校验失败。"
    base64 -d > "$1/service" <<'PAYLOAD'
IyBmcmVtb250LWNlYy12MQpbVW5pdF0KRGVzY3JpcHRpb249RnJlbW9udCBIRE1JLUNFQyByZWNv
dmVyeSBtb2R1bGUgKHByZS1sb2dpbiBvbmx5KQpBZnRlcj1sb2NhbC1mcy50YXJnZXQgc3lzdGVt
ZC11ZGV2LXRyaWdnZXIuc2VydmljZQpCZWZvcmU9c3lzdGVtZC11c2VyLXNlc3Npb25zLnNlcnZp
Y2UgZGlzcGxheS1tYW5hZ2VyLnNlcnZpY2UKQ29uZGl0aW9uUGF0aEV4aXN0cz0vdmFyL2xpYi9m
cmVtb250LWNlYy9hcm1lZApDb25kaXRpb25LZXJuZWxDb21tYW5kTGluZT0hZnJlbW9udF9jZWMu
ZGlzYWJsZT0xClJlZnVzZU1hbnVhbFN0YXJ0PXllcwoKW1NlcnZpY2VdClR5cGU9b25lc2hvdApF
eGVjU3RhcnQ9L3Vzci9iaW4vYmFzaCAvdmFyL2xpYi9mcmVtb250LWNlYy9tYW5hZ2UgYm9vdApU
aW1lb3V0U3RhcnRTZWM9MzVzCgpbSW5zdGFsbF0KV2FudGVkQnk9bXVsdGktdXNlci50YXJnZXQK
PAYLOAD
    checkhash "$1/service" 23f16aa1029b9a41fdab7d74debdeb3cafcf7dba6f6ac87d449f86ed9e7b2abc || die "Invalid payload service." "内嵌文件 service 校验失败。"
    base64 -d > "$1/cros-ec-cec.ko" <<'PAYLOAD'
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
AAACd3TGg58AAAABvhAnAABIid/oAAAAAIC7ngAAAAB0SEyLZCQoTItsJDBIx8cAAAAASItcJBhI
i2wkIEyLdCQ4TIt8JEBIg8RI6QAAAABAhO1Ix8YAAAAASMfAAAAAAEgPRfDpbP///0yLZCQoTIts
JDDpAAAAAEyLZCQoTItsJDDpAAAAAEyJ+r4QAAAAvw8AAADoAAAAAEyJ+r4QAAAAvw8AAADoAAAA
AAAAAAAAAAAAiBMAAAoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACIEwAACgAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAIgTAAAKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAiBMAAAoAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj
cm9zX2VjX2NlYwBlbgBkaXMAZXJyb3IgJXNhYmxpbmcgQ0VDIG9uIEVDOiAlZAoAQ0VDIHJlYWQg
ZmFpbGVkOiAlZAoAaW52YWxpZCBFQyBDRUMgZnJhbWU6ICVkLyV1CgBDRUMgUlggZHJhaW4gbGlt
aXQgcmVhY2hlZAoARUMgcmVwb3J0cyAwIENFQyBwb3J0cwoAVmFsdmUARnJlbW9udABjcm9zLWVj
LWNlYwBubyBjb25uIGZvciBwb3J0ICVkCgBmYWlsZWQgdG8gcmVnaXN0ZXIgbm90aWZpZXIKAHRp
bWVvdXQAY2xhaW0AYnVzeQBjcm9zLWVjLWNlYy5jAAEzACVzICVzOiAAZnJlbW9udC5oAAE0AEFN
RABMaWxhYwAwMDAwOjAzOjAwLjAAT0VNAEY3RgBHb29nbGUARml6egAwMDAwOjAwOjAyLjAAQnJh
c2sATW9saQBLaW5veABLdWxkYXgAQXVyYXNoAEdsYWRpb3MATGlzYm9uAERpYmJpAENvbnN0aXR1
dGlvbgBCb3h5AFRhcmFuemEARGV4aQBEaXRhAERpcmtzAE1veGllAEt1bG5leABNb3hvZQBEaXJr
c29uADAwMDA6MDY6MDAuMABQb3J0IEQAUG9ydCBBAFBvcnQgQgBQb3J0IEMAAABlcnJvciBzZXR0
aW5nIENFQyBsb2dpY2FsIGFkZHJlc3Mgb24gRUM6ICVkCgAAAABmcmVtb250LWNlYyBwZW5kaW5n
PSV1IHJldHJpZXM9JXUgZGVmZXJyZWQ9JXUgYnJva2VuPSV1CgAAAAAAAAAAcmVjZWl2ZWQgQ0VD
IGV2ZW50IGZvciBpbnZhbGlkIHBvcnQgJWQKAHJlY2VpdmVkIGNlY19tZXNzYWdlIG9uIGRldmlj
ZSB3aXRoICVkIHBvcnRzCgAAAGZhaWxlZCB0byB1bnJlZ2lzdGVyIG5vdGlmaWVyCgAAQ0VDIG5v
dGlmaWVyIG5vdCBjb25maWd1cmVkIGZvciB0aGlzIGhhcmR3YXJlCgAARUMgcmVwb3J0cyB0b28g
bWFueSBwb3J0czogJWQKAABlcnJvciBnZXR0aW5nIENFQyB3cml0ZSBjb21tYW5kIHZlcnNpb246
ICVkCgAAAAB2MCB3cml0ZSBjb21tYW5kIG9ubHkgc3VwcG9ydHMgMSBwb3J0LCAlZCByZXBvcnRl
ZAoAAAAAAAE0ZnJlbW9udC1jZWM6IHJlY292ZXJ5IGNhdXNlPSVzIG9mZj0lZCBvbj0lZCByZXN0
b3JlPSVkIG1hc2s9JTA0eAoAAAAAAAEzZnJlbW9udC1jZWM6IHJlc3RvcmUgZmFpbGVkLCBUWCBw
YXVzZWQgdW50aWwgQ0VDIHJlLWVuYWJsZSBvciByZWJvb3QKAGVycm9yIHdyaXRpbmcgQ0VDIG1z
ZyBvbiBFQzogJWQKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAY3Jvc19lY19jZWNfc2V0X2xvZ19h
ZGRyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADoAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AABjcm9zX2VjX2NlY19lY19lbmFibGUAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAyAQAAAAAAAAAAAAAAAAAAAAAAAAAAAABmbXRfcmVjb3ZlcgAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEQBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGNy
b3NfZWNfY2VjX3RyYW5zbWl0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAABkBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGNyb3NfZWNfY2VjX2luaXRfcG9y
dAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAF0CAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABjcm9zX2VjX2NlY19nZXRfd3JpdGVf
Y21kX3ZlcnNpb24AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAALAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAADgCAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGNyb3NfZWNfY2VjX2dldF9u
dW1fcG9ydHMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABEC
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAXAgAAAAAAAAAAAAAAAAAAAAAAAAAAAABjcm9zX2VjX2NlY19maW5kX2hkbWlfZGV2AAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADmAQAAAAAAAAAAAAAA
AAAAAAAAAAAAAABoYW5kbGVfY2VjX21lc3NhZ2UAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABvAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAkQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJcAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACdAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAABjcm9zX2VjX2NlY19yZWFkX21lc3NhZ2UAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACqAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABoYW5k
bGVfY2VjX2V2ZW50AAAAAAAAAAAAAAAAAAAAAGNyb3NfZWNfY2VjX3Byb2JlAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKgCAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAGNyb3NfZWNfY2VjX3JlbW92ZQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM8CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAABjcm9zLWVjLWNlYwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJCQkJCQkJCQkJCQkJCQkJDz
Dx766AAAAABIx8IAAAAASMfGAAAAAEjHxwAAAADpAAAAAAAAAAAAkJCQkJCQkJCQkJCQkJCQkPMP
HvpIx8cAAAAA6QAAAABsaWNlbnNlPUdQTABhdXRob3I9TmVpbCBBcm1zdHJvbmcgPG5hcm1zdHJv
bmdAYmF5bGlicmUuY29tPgBkZXNjcmlwdGlvbj1DRUMgZHJpdmVyIGZvciBDaHJvbWVPUyBFQ3MA
dmVyc2lvbj0xLjEuMC1mcmVtb250AHNyY3ZlcnNpb249NENENEIwMkY0RjJGMDE0NzZGQkE2ODUA
YWxpYXM9cGxhdGZvcm06Y3Jvcy1lYy1jZWMAZGVwZW5kcz1jZWMsY3Jvcy1lYy1wcm90bwBuYW1l
PWNyb3NfZWNfY2VjAHJldHBvbGluZT1ZAHZlcm1hZ2ljPTcuMi4xNS12YWx2ZS1zdGFibGUzLjkt
My0xLW5lcHR1bmUtNzItZzExM2QwZTc5ZjNiMiBTTVAgcHJlZW1wdCBtb2RfdW5sb2FkIAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABHQ0M6IChHTlUp
IDE2LjEuMSAyMDI2MDYyNQAAR0NDOiAoR05VKSAxNi4xLjEgMjAyNjA2MjUAAEdDQzogKEdOVSkg
MTYuMS4xIDIwMjYwNjI1AAAAAAAEAAAAEAAAAAUAAABHTlUAAgAAwAQAAAABAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAgAAAADAgAAAAAAAAgAAAADAgAAAAAAAAgAAAADAhAAAAADAigAAAADAjAAAAADAigA
AAADAhAAAAADAggAAAADAigAAAADAgAAAAAAAAgAAAADAhAA8P+DAhgA8P+DAhAA8P+DAggAAAAD
AhgAAAADAggAAAADAhgAAAADAgAAAAAAAAgAAAADAhAAAAADAggAAAADAgAAAAAAAAgAAAADAhAA
AAADAhgAAAADAiAAAAADAigAAAADAjAA0P+DAjgA0P+DAjAA0P+DAigAAAADAiAAAAADAhgAAAAD
AhAAAAADAggAAAADAjgA0P+DAjAA0P+DAigAAAADAiAAAAADAhgAAAADAhAAAAADAggAAAADAgAA
AAAAAAgAAAADAhAA8P+DAhgA8P+DAjAA8P+DAjgA8P+DAjAA8P+DAhgA8P+DAhAA8P+DAggAAAAD
AjAA8P+DAgAAAAAAAAgAAAADAlgAAAADAggAAAADAlgAAAADAlgA4P+DAmAA4P+DAlgA4P+DAlgA
AAADAlgA4P+DAlgAAAADAlgA4P+DAlgAAAADAlgA4P+DAlgAAAADAlgA4P+DAlgAAAADAlgA4P+D
AlgAAAADAlgA4P+DAgAAAAAAAAgAAAADAjAAAAADAjAA2P+DAjAAAAADAggAAAADAigAAAADAigA
4P+DAigAAAADAggAAAADAgAAAAAAAAgAAAADAjgAAAADAjgA0P+DAjgAAAADAggAAAADAgAAAAAA
AAgAAAADAhAA8P+DAhgA8P+DAiAA8P+DAhgA8P+DAhAA8P+DAggAAAADAiAA8P+DAgAAAAAAAAgA
AAADAmAAAAADAmAA0P+DAmgA0P+DAmAA0P+DAmgA0P+DAmAA0P+DAmAAAAADAggAAAADAmAA0P+D
AgAAAAAAAAgAAAADAlAAAAADAlAA0P+DAlAAAAADAggAAAADAlAA0P+DAlAAAAADAggAAAADAlAA
0P+DAlAAAAADAggAAAADAlAA0P+DAlAAAAADAggAAAADAlAA0P+DAlAAAAADAggAAAADAlAA0P+D
AlAAAAADAggAAAADAlAA0P+DAlAAAAADAggAAAADAlAA0P+DAgAAAAAAAAgAAAADAgAAAAAGAgAA
AABGAtj/AABKAgAAAABGAgAAAAAGAggAAAADAtj/AABKAgAAAAAAAAgAAAADAhAA8P+DAhgA8P+D
AigA8P+DAhgA8P+DAhAA8P+DAggAAAADAgAAAAAAAAgAAAADAgAAAAAAACgAAAADAjAA8P+DAlgA
4P+DAlgAAAADAlgA4P+DAlgAAAADAjgAAAADAmAA0P+DAlAA0P+DAlAAAAADAggAAAADAlAA0P+D
Atj/AABKAgAAAAAAAAgAAAADAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAUAAAAAwAAAEdOVQCq/ASY
27DP6Kib0J4vLJu/S+Or3QAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGNyb3NfZWNfY2VjAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAYAAAAEAAAA
AQEAAExpbnV4AAAAAAAAAAYAAAABAAAAAAEAAExpbnV4AAAAAAAAABN8Nq12J8TdVZMhdrsOzb1Q
QfyCn+sBACAAAAAAAAAA0BcAANAXAACREAAAAAAAAAAAAAAAAAAAAAAACpUAAAAAAAAAAgAABUAA
AACLAgAAjgAAAAAAAACPAgAAbwAAAAAAAAAAAAAAAwAABUAAAAD5AgAAkgAAAAAAAADvAgAAkQAA
AAAAAACPAgAAbwAAAAAAAAAAAAAAAAAAAwAAAADIAAAACwAAAAIAAAAAAAAAAAAAAwAAAADHAAAA
CwAAAAAAAAAAAAAAAgAABA0AAADnBQAAewAAAAAAAADwBQAAtgAAABgAAAAAAAAAAAAAAwAAAADK
AAAACwAAABIAAAAAAAAABAAADQsAAAAAAAAAJQAAAAAAAAAaAAAAAAAAABoAAAAAAAAAXgAAAAAA
AAAAAAACqAAAAAAAAAAAAAACJAAAAAAAAAACAAANCwAAAAAAAAAlAAAAAAAAACgAAAAAAAAAAAAA
AqUAAAAAAAAAAAAAAicAAAAAAAAAAAAAAqYAAAAAAAAAAAAAAogAAAAAAAAAAAAAApMAAAAAAAAA
AAAAAwAAAACQAAAACwAAAAIAAAAAAAAAAAAACocAAAAAAAAAAgAADQsAAAAAAAAAKwAAAAAAAACG
AAAAAAAAAAAAAAIvAAAAAAAAAAIAAA0LAAAAAAAAACsAAAAAAAAAxgAAAAAAAAAAAAACMQAAAAAA
AAABAAANAAAAAAAAAAArAAAAAAAAAAAAAAIzAAAAAAAAAAQAAA0LAAAAAAAAACsAAAAAAAAAxgAA
AAAAAADEAAAAAAAAADYAAAAAAAAAAAAAApUAAAAAAAAAAAAAAjUAAAAAAAAAAgAADQAAAAAAAAAA
KwAAAAAAAAA5AAAAAAAAAAAAAAIdAAAAAAAAAAAAAAI4AAAAAAAAAAIAAA0AAAAAAAAAACsAAAAA
AAAAaAAAAAAAAAAAAAACOwAAAAAAAAACAAANCwAAAAAAAAArAAAAAAAAAGgAAAAAAAAAAAAAAj0A
AAAAAAAAAgAADYYAAAAAAAAAKwAAAAAAAABdAAAAAAAAAAAAAAI/AAAAAAAAAAIAAA0LAAAAAAAA
ACsAAAAAAAAANgAAAAAAAAAAAAACQQAAAAAAAAAAAAACiwAAAAAAAAAAAAACLgAAAAAAAAAAAAAC
lgAAAAAAAAAAAAAClwAAAAAAAAAAAAACmAAAAAAAAAAAAAADAAAAAEkAAAALAAAAEAAAAAAAAAAA
AAACnQAAAAAAAAAAAAAKjQAAAAAAAAAAAAADAAAAAEoAAAALAAAAFwAAAAAAAAAAAAAKSwAAAAAA
AAAAAAACpwAAAAAAAAAAAAACSgAAAAAAAAAAAAACvQAAAAAAAAACAAANCwAAAFIKAAArAAAAwA8A
AIYAAAAAAAAAAwAADQsAAAAPEAAAZQAAABIQAAAQAAAAKBAAAF4AAAAAAAAAAwAADQAAAADSBgAA
SQAAAHkBAAB2AAAAXgEAAMoAAAAAAAAAAgAADQsAAABSCgAAKwAAAJcQAADGAAAAAAAAAAQAAA0L
AAAAUgoAACsAAAB3CgAAxgAAANEQAADEAAAASgEAADYAAAAAAAAAAgAADYYAAAD3EAAAKwAAAPkQ
AAA5AAAAAAAAAAMAAA0AAAAACBEAAE8AAAD3EAAAKwAAAAoRAACGAAAAAAAAAAIAAA0AAAAACBEA
AE8AAAAhEQAAGgAAAAAAAAACAAANAAAAAFIKAAArAAAAeQEAADkAAAAAAAAAAgAADQAAAABSCgAA
KwAAAEIRAABoAAAAAAAAAAAAAAJcAAAAAAAAAAAAAApaAAAAAAAAAAAAAAoFAAAAAAAAAAAAAAIF
AAAAAAAAAAAAAAIAAAAAAAAAAAAAAAIYAAAAAAAAAAAAAA0LAAAAAAAAAAAAAA0AAAAAAAAAAAAA
AAIRAAAAAAAAAAAAAAoCAAAAAAAAAAAAAAIcAAAAAAAAAAAAAAITAAAAAAAAAAAAAAIJAAAAAAAA
AAAAAAMAAAAAhQAAAAsAAAAQAAAAAAAAAAAAAAIWAAAAAAAAAAAAAAMAAAAABQAAAAsAAAAgAAAA
AAAAAAAAAAJjAAAAAAAAAAAAAAIKAAAAAAAAAAAAAALGAAAAAAAAAAAAAAJbAAAAAAAAAAAAAAMA
AAAAhQAAAAsAAAAEAAAAAAAAAAAAAAMAAAAAgwAAAAsAAAAQAAAAAAAAAAAAAAMAAAAAhQAAAAsA
AAAwAAAAAAAAAAAAAAIUAAAAAAAAAAAAAAMAAAAABQAAAAsAAAAPAAAAAAAAAAAAAAMAAAAAxgAA
AAsAAAAFAAAAAAAAAAAAAAMAAAAABQAAAAsAAAAoAAAAAAAAAAAAAAMAAAAADAAAAAsAAAAIAAAA
AAAAAAAAAALKAAAAAAAAAAAAAAMAAAAAygAAAAsAAAAAAAAAAAAAAAAAAAMAAAAAygAAAAsAAAAQ
AAAAAAAAAAAAAAMAAAAAwwAAAAsAAAAIAAAAAAAAAAAAAAIGAAAAAAAAAAAAAAMAAAAAygAAAAsA
AAADAAAAAAAAAAAAAAIVAAAAAAAAAAEAAA0AAAAAcAoAAGQAAAAAAAAAAQAADQsAAABDCAAAawAA
AAAAAAABAAANCwAAAGQRAABxAAAAAAAAAAEAAA0AAAAAZBEAAHEAAABpEQAAAAAACA4AAABvEQAA
AAAACBcAAAB1EQAAAAAACBoAAAB7EQAAAAAACA8AAACBEQAAAAAACBkAAACGEQAAAAAACAEAAABb
DQAADQAABGgAAABoDQAAMAAAAAAAAAB0DQAAMAAAAEAAAACMDQAAMAAAAIAAAACkDQAAMgAAAMAA
AACyDQAANAAAAAABAADEDQAANwAAAEABAADSDQAAOgAAAIABAADsDQAAPAAAAMABAAD4DQAANAAA
AAACAAACDgAAPgAAAEACAAARDgAAQAAAAIACAAAmDgAANAAAAMACAAAxDgAAQgAAAAADAACTCgAA
MQAABNgFAACfCgAAYgAAAAAAAAClCgAAaQAAAEAAAACqCgAAjAAAAEABAAD3CAAAEgAAAIAfAACy
CgAAfAAAAEAgAAC1CgAADAAAAIAgAADECgAAGgAAAAAhAADWCgAADAAAAEAhAADhCgAAQwAAAMAh
AADuCgAAhgAAAAAiAAADCwAAhgAAAAgiAAAgCwAAGgAAACAiAAAwCwAAXwAAAEAiAAA/CwAABwAA
AIAiAABRCwAAXwAAAIAjAABZCwAAywAAAMAjAABnCwAARAAAAIAkAACSCAAAXgAAAMAkAABrCwAA
xAAAAAAlAAB4CwAAxgAAACAlAADCAgAAwwAAADAlAACMCwAAhgAAAEAlAACWCwAAhgAAAEglAACh
CwAAhgAAAFAlAAC3CwAAhgAAAFglAADGCwAAhgAAAGAlAADXCwAAhgAAAGglAADlCwAAhgAAAHAl
AAD1CwAAhgAAAHglAAANDAAAxgAAAIAlAAAcDAAAxAAAAKAlAAAsDAAAxAAAAMAlAAA8DAAAxAAA
AOAlAABJDAAALAAAAAAmAABWDAAALAAAAEAmAABkDAAAhgAAAIAmAABwDAAAlAAAAKAmAAB6DAAA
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
YgYAAMgAAAAAAAAAbQYAAHgAAAAAAAAAeQYAAAIAAAQTAAAAlwYAAMoAAAAAAAAAogYAALQAAAAI
AAAADwQAAAUAAAQKAAAAMgQAAMcAAAAAAAAANwQAAMcAAAAQAAAAPQQAAMgAAAAgAAAARwQAAMcA
AABAAAAAUgQAACEAAABQAAAAVwQAAAQAAAYEAAAAagQAAAAAAAB+BAAAAQAAAJIEAAACAAAApgQA
AAMAAAC7BAAAAAAAEAQAAAD7EAAAAAAADFUAAAAVEQAAAAAADFYAAAAkEQAAAAAADFcAAAAxEQAA
AAAADFgAAABPDgAAFwAABKgAAABwCgAACAAAAAAAAABdDgAAGgAAAMACAABkDgAAGgAAAOACAABq
AQAAGgAAAAADAABtDgAAxQAAAEADAABxDgAAxQAAAIADAAB9DgAAxQAAAMADAACJDgAAxQAAAAAE
AACUDgAAxQAAAEAEAACdDgAAGgAAAIAEAAClDgAAGgAAAKAEAACxDgAAhgAAAMAEAAC4DgAAhgAA
AMgEAADADgAAhgAAANAEAADHDgAAhgAAANgEAADPDgAAhgAAAOAEAADZDgAAhgAAAOgEAADkDgAA
hgAAAPAEAADrDgAAhgAAAPgEAAD0DgAAhgAAAAAFAAAADwAAhgAAAAgFAAAODwAAhgAAABAFAAAa
DwAAhgAAABgFAABHEQAAAAAADFkAAABWEQAAAAAADH0AAACLEQAAAAAACMIAAACjBwAAAwAABgQA
AACyBwAAAQAAAMYHAAACAAAA3gcAAAQAAACTEQAAAAAACIEAAACXEQAAAAAACIIAAACbEQAAAAAA
CIMAAACfEQAAAAAACIQAAACjEQAAAAAACIUAAACmEQAAAAAACMMAAACvEQAAAAAACMQAAAC4EQAA
AAAACMUAAADBEQAAAAAACMYAAADJEQAAAAAACBsAAABjZWNfbXNnAHR4X3RzAHJ4X3RzAGxlbgB0
aW1lb3V0AHNlcXVlbmNlAGZsYWdzAG1zZwByZXBseQByeF9zdGF0dXMAdHhfc3RhdHVzAHR4X2Fy
Yl9sb3N0X2NudAB0eF9uYWNrX2NudAB0eF9sb3dfZHJpdmVfY250AHR4X2Vycm9yX2NudABjZWNf
bG9nX2FkZHJzAGxvZ19hZGRyAGxvZ19hZGRyX21hc2sAY2VjX3ZlcnNpb24AbnVtX2xvZ19hZGRy
cwB2ZW5kb3JfaWQAb3NkX25hbWUAcHJpbWFyeV9kZXZpY2VfdHlwZQBsb2dfYWRkcl90eXBlAGFs
bF9kZXZpY2VfdHlwZXMAZmVhdHVyZXMAY2VjX2RybV9jb25uZWN0b3JfaW5mbwBjYXJkX25vAGNv
bm5lY3Rvcl9pZABkcm0AcmF3AGNlY19jb25uZWN0b3JfaW5mbwB0eXBlAGNlY19ldmVudF9zdGF0
ZV9jaGFuZ2UAcGh5c19hZGRyAGhhdmVfY29ubl9pbmZvAGNlY19ldmVudF9sb3N0X21zZ3MAbG9z
dF9tc2dzAHN0YXRlX2NoYW5nZQBjZWNfZXZlbnQAdHMAZXZlbnQAZWNfcGFyYW1zX2dldF9jbWRf
dmVyc2lvbnNfdjEAY21kAGVjX3Jlc3BvbnNlX2dldF9jbWRfdmVyc2lvbnMAdmVyc2lvbl9tYXNr
AGVjX3Jlc3BvbnNlX2dldF9mZWF0dXJlcwBlY19sZWRfY29sb3JzAEVDX0xFRF9DT0xPUl9SRUQA
RUNfTEVEX0NPTE9SX0dSRUVOAEVDX0xFRF9DT0xPUl9CTFVFAEVDX0xFRF9DT0xPUl9ZRUxMT1cA
RUNfTEVEX0NPTE9SX1dISVRFAEVDX0xFRF9DT0xPUl9BTUJFUgBFQ19MRURfQ09MT1JfQ09VTlQA
ZWNfcmVzcG9uc2VfbW90aW9uX3NlbnNlX2ZpZm9faW5mbwBzaXplAGNvdW50AHRpbWVzdGFtcAB0
b3RhbF9sb3N0AGxvc3QAZWNfdGVtcF90aHJlc2hvbGRzAEVDX1RFTVBfVEhSRVNIX1dBUk4ARUNf
VEVNUF9USFJFU0hfSElHSABFQ19URU1QX1RIUkVTSF9IQUxUAEVDX1RFTVBfVEhSRVNIX0NPVU5U
AGZsb2F0AGVjX21rYnBfZXZlbnQARUNfTUtCUF9FVkVOVF9LRVlfTUFUUklYAEVDX01LQlBfRVZF
TlRfSE9TVF9FVkVOVABFQ19NS0JQX0VWRU5UX1NFTlNPUl9GSUZPAEVDX01LQlBfRVZFTlRfQlVU
VE9OAEVDX01LQlBfRVZFTlRfU1dJVENIAEVDX01LQlBfRVZFTlRfRklOR0VSUFJJTlQARUNfTUtC
UF9FVkVOVF9TWVNSUQBFQ19NS0JQX0VWRU5UX0hPU1RfRVZFTlQ2NABFQ19NS0JQX0VWRU5UX0NF
Q19FVkVOVABFQ19NS0JQX0VWRU5UX0NFQ19NRVNTQUdFAEVDX01LQlBfRVZFTlRfUENIRwBFQ19N
S0JQX0VWRU5UX0NPVU5UAHJlc2VydmVkAGluZm8AZWNfcmVzcG9uc2VfZ2V0X25leHRfZGF0YV92
MwBrZXlfbWF0cml4AGhvc3RfZXZlbnQAaG9zdF9ldmVudDY0AHNlbnNvcl9maWZvAGJ1dHRvbnMA
c3dpdGNoZXMAZnBfZXZlbnRzAHN5c3JxAGNlY19ldmVudHMAY2VjX21lc3NhZ2UAZWNfcmVzcG9u
c2VfZ2V0X25leHRfZXZlbnRfdjMAZXZlbnRfdHlwZQBkYXRhAGVjX3BhcmFtc19jZWNfd3JpdGUA
ZWNfcGFyYW1zX2NlY193cml0ZV92MQBwb3J0AG1zZ19sZW4AZWNfcGFyYW1zX2NlY19yZWFkAGVj
X3Jlc3BvbnNlX2NlY19yZWFkAGVjX3BhcmFtc19jZWNfc2V0AHZhbABlY19yZXNwb25zZV9jZWNf
cG9ydF9jb3VudABwb3J0X2NvdW50AGNlY19jb21tYW5kAENFQ19DTURfRU5BQkxFAENFQ19DTURf
TE9HSUNBTF9BRERSRVNTAENFQ19DTURfUEhZU0lDQUxfQUREUkVTUwBDRUNfQ01EX1dBS0VfRU5B
QkxFAG1rYnBfY2VjX2V2ZW50AEVDX01LQlBfQ0VDX1NFTkRfT0sARUNfTUtCUF9DRUNfU0VORF9G
QUlMRUQARUNfTUtCUF9DRUNfSEFWRV9EQVRBAGNyb3NfZWNfY29tbWFuZAB2ZXJzaW9uAGNvbW1h
bmQAb3V0c2l6ZQBpbnNpemUAcmVzdWx0AGNyb3NfZWNfZGV2aWNlAHBoeXNfbmFtZQBkZXYAY3Jv
c19jbGFzcwBjbWRfcmVhZG1lbQBtYXhfcmVxdWVzdABtYXhfcmVzcG9uc2UAbWF4X3Bhc3N0aHJ1
AHByb3RvX3ZlcnNpb24AcHJpdgBpcnEAZGluAGRvdXQAZGluX3NpemUAZG91dF9zaXplAHdha2Vf
ZW5hYmxlZABzdXNwZW5kZWQAcmVnaXN0ZXJlZABjbWRfeGZlcgBwa3RfeGZlcgBsb2NrZGVwX2tl
eQBsb2NrAG1rYnBfZXZlbnRfc3VwcG9ydGVkAGhvc3Rfc2xlZXBfdjEAZXZlbnRfbm90aWZpZXIA
ZXZlbnRfZGF0YQBldmVudF9zaXplAGhvc3RfZXZlbnRfd2FrZV9tYXNrAGxhc3RfcmVzdW1lX3Jl
c3VsdABzdXNwZW5kX3RpbWVvdXRfbXMAbGFzdF9ldmVudF90aW1lAG5vdGlmaWVyX3JlYWR5AGVj
AHBkAHBhbmljX25vdGlmaWVyAGNyb3NfZWNfZGV2AGNsYXNzX2RldgBncm91cABlY19kZXYAZGVi
dWdfaW5mbwBoYXNfa2Jfd2FrZV9hbmdsZQBjbWRfb2Zmc2V0AGNyb3NfZWNfZGVidWdmcwBjZWNf
ZGV2bm9kZQBtaW5vcgB1bnJlZ2lzdGVyZWQAbG9ja19maHMAZmhzAGNlY19kYXRhAGxpc3QAeGZl
cl9saXN0AGFkYXAAbWF0Y2hfbGVuAG1hdGNoX3JlcGx5AGZoAHdvcmsAYwBhdHRlbXB0cwBibG9j
a2luZwBjb21wbGV0ZWQAY2VjX2FkYXB0ZXIAb3duZXIAbmFtZQBkZXZub2RlAHJjAHRyYW5zbWl0
X3F1ZXVlAHRyYW5zbWl0X3F1ZXVlX3N6AHdhaXRfcXVldWUAdHJhbnNtaXR0aW5nAHRyYW5zbWl0
X2luX3Byb2dyZXNzAHRyYW5zbWl0X2luX3Byb2dyZXNzX2Fib3J0ZWQAeGZlcl90aW1lb3V0X21z
AGt0aHJlYWRfY29uZmlnAGNvbmZpZ19jb21wbGV0aW9uAGt0aHJlYWQAa3RocmVhZF93YWl0cQBv
cHMAY2FwYWJpbGl0aWVzAGF2YWlsYWJsZV9sb2dfYWRkcnMAbmVlZHNfaHBkAGlzX2VuYWJsZWQA
aXNfY2xhaW1pbmdfbG9nX2FkZHJzAGlzX2NvbmZpZ3VyaW5nAG11c3RfcmVjb25maWd1cmUAaXNf
Y29uZmlndXJlZABjZWNfcGluX2lzX2hpZ2gAYWRhcF9jb250cm9sc19waHlzX2FkZHIAbGFzdF9p
bml0aWF0b3IAbW9uaXRvcl9hbGxfY250AG1vbml0b3JfcGluX2NudABmb2xsb3dlcl9jbnQAY2Vj
X2ZvbGxvd2VyAGNlY19pbml0aWF0b3IAcGFzc3Rocm91Z2gAbG9nX2FkZHJzAGNvbm5faW5mbwB0
eF90aW1lb3V0X2NudAB0eF9sb3dfZHJpdmVfbG9nX2NudAB0eF9lcnJvcl9sb2dfY250AG5vdGlm
aWVyAHBpbgBjZWNfZGlyAGlucHV0X3BoeXMAY2VjX2ZoAG1vZGVfaW5pdGlhdG9yAG1vZGVfZm9s
bG93ZXIAd2FpdABldmVudHMAcXVldWVkX2V2ZW50cwB0b3RhbF9xdWV1ZWRfZXZlbnRzAGNvcmVf
ZXZlbnRzAG1zZ3MAcXVldWVkX21zZ3MAY2VjX2V2ZW50X2VudHJ5AGV2AGNlY19hZGFwX29wcwBh
ZGFwX2VuYWJsZQBhZGFwX21vbml0b3JfYWxsX2VuYWJsZQBhZGFwX21vbml0b3JfcGluX2VuYWJs
ZQBhZGFwX2xvZ19hZGRyAGFkYXBfdW5jb25maWd1cmVkAGFkYXBfdHJhbnNtaXQAYWRhcF9uYl90
cmFuc21pdF9jYW5jZWxlZABhZGFwX3N0YXR1cwBhZGFwX2ZyZWUAZXJyb3JfaW5qX3Nob3cAZXJy
b3JfaW5qX3BhcnNlX2xpbmUAY29uZmlndXJlZAByZWNlaXZlZABjZWNfbm90aWZpZXIAY2VjX3Bp
bgBmcmVtb250X2d1YXJkAHRpY2tldAB0aW1lb3V0cwBkdWUAcXVpZXRfdW50aWwAcmV0cnlfYWZ0
ZXIAYnVzeV91bnRpbABwb2xsX2R1ZQBzdHJpa2VzAGNvbnNlY3V0aXZlAGFjdGl2ZQBzdG9wcGVk
AGFzbGVlcABwZW5kaW5nAHJlcXVlc3RlZABkZWxpdmVyaW5nAGJyb2tlbgBjb29sZG93bgBjbGFp
bV9mYXVsdAB0aW1lb3V0X2ZhdWx0AHByZV9zdXNwZW5kAHN0YXRzX2NsZWFyZWQAY3Jvc19lY19j
ZWNfcG9ydABwb3J0X251bQBub3RpZnkAcnhfbXNnAGNyb3NfZWNfY2VjAGd1YXJkAGNyb3NfZWMA
d3JpdGVfY21kX3ZlcnNpb24AbnVtX3BvcnRzAHBvcnRzAGNlY19kbWlfbWF0Y2gAc3lzX3ZlbmRv
cgBwcm9kdWN0X25hbWUAZGV2bmFtZQBjb25ucwBlbmFibGUAY3Jvc19lY19jZWNfYWRhcF9lbmFi
bGUAY3Jvc19lY19jZWNfZHJpdmVyX2V4aXQAY3Jvc19lY19jZWNfZHJpdmVyX2luaXQAbmIAcXVl
dWVkX2R1cmluZ19zdXNwZW5kAF9ub3RpZnkAY3Jvc19lY19jZWNfZXZlbnQAY3Jvc19lY19jZWNf
cHJvYmUAY3Jvc19lY19jZWNfcmVjZWl2ZWRfbWVzc2FnZQBjcm9zX2VjX2NlY19yZW1vdmUAY3Jv
c19lY19jZWNfcmVzdW1lAGxvZ2ljYWxfYWRkcgBjcm9zX2VjX2NlY19zZXRfbG9nX2FkZHIAY3Jv
c19lY19jZWNfc3VzcGVuZABzaWduYWxfZnJlZV90aW1lAGNyb3NfZWNfY2VjX3RyYW5zbWl0AGEA
bQBmbXRfY2xhaW1pbmcAZwBzdWJtaXR0aW5nAGZtdF9yZWNvdmVyAG1zAGZtdF9zY2hlZHVsZQBm
cmVtb250X2NhbmNlbGVkAGZpbGUAZnJlbW9udF9zdGF0dXMAZnJlbW9udF93YXRjaABwZGV2AF9f
czY0AF9fdTE2AF9fdTMyAF9fdTY0AF9fdTgAYm9vbABrdGltZV90AHM2NAB1MTYAdTMyAHU2NAB1
OAB1aW50MTZfdAB1aW50MzJfdAB1aW50NjRfdAB1aW50OF90AHdhaXRfcXVldWVfaGVhZF90AJ/r
AQAgAAAAAAAAAHQBAAB0AQAASgEAAAAAAAAAAAAAAQAAAAAAAAEBAAAACAAABAcAAAAAAAAEMAAA
ABcAAAAAAAAEKAAAAC4AAAAAAAAEaAAAADMAAAAAAAABAQAAAAgAAAA4AAAAAAAABGAAAAA+AAAA
AAAABCAAAABJAAAAAAAABFgAAABWAAAAAAAABMAAAABdAAAAAAAABBADAABkAAAAAAAAAQQAAAAg
AAABaAAAAAAAAAQQAAAAcgAAAAAAAAQAAAAAgQAAAAAAAAEIAAAAQAAAAY8AAAAAAAABCAAAAEAA
AACmAAAAAAAAAQgAAABAAAAAuAAAAAAAAARABQAAvwAAAAAAAAQYAAAAxQAAAAAAAAQYAAAA1AAA
AAAAAARYAwAA5AAAAAAAAASACAAA6wAAAAAAAARwAAAA9AAAAAAAAAECAAAAEAAAAAcBAAAAAAAE
ABgAABMBAAAAAAABAQAAAAgAAAAhAQAAAAAAAQQAAAAgAAAALgEAAAAAAAQYAAAAPgEAAAAAAAQg
AAAAAF9Cb29sAGF0dHJpYnV0ZV9ncm91cABibG9ja2luZ19ub3RpZmllcl9oZWFkAGNkZXYAY2hh
cgBjbGFzcwBjb21wbGV0aW9uAGRlbGF5ZWRfd29yawBkZW50cnkAZGV2aWNlAGludABsaXN0X2hl
YWQAbG9ja19jbGFzc19rZXkAbG9uZyBsb25nIGludABsb25nIGxvbmcgdW5zaWduZWQgaW50AGxv
bmcgdW5zaWduZWQgaW50AG1vZHVsZQBtdXRleABub3RpZmllcl9ibG9jawBwbGF0Zm9ybV9kZXZp
Y2UAcmNfZGV2AHNlcV9maWxlAHNob3J0IHVuc2lnbmVkIGludAB0YXNrX3N0cnVjdAB1bnNpZ25l
ZCBjaGFyAHVuc2lnbmVkIGludAB3YWl0X3F1ZXVlX2hlYWQAd29ya19zdHJ1Y3QAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAGAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAwAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAMAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAwAOAAAAAAAAAAAAAAAAAAAAAADTBAAAAgADABAAAAAAAAAAXwAAAAAAAADmBAAAAgAD
AIAAAAAAAAAARAAAAAAAAAABAAAAAgAMABAAAAAAAAAAIwAAAAAAAAAZAAAAAQAGAIAAAAAAAAAA
0AAAAAAAAAD9BAAAAgADAOAAAAAAAAAAggAAAAAAAAAsAAAAAgADAPcgAAAAAAAAHwAAAAAAAAAc
BQAAAgADAIABAAAAAAAAcAAAAAAAAAA/BQAAAgADAAACAAAAAAAACQEAAAAAAABKAAAAAgAOABAA
AAAAAAAAEAAAAAAAAABUBQAAAgADACADAAAAAAAARwAAAAAAAABnBQAAAgADAIADAAAAAAAAAQEA
AAAAAAB/BQAAAgADAKAEAAAAAAAAeAAAAAAAAABiAAAAAgADABYhAAAAAAAANAAAAAAAAACiBQAA
AgADADAFAAAAAAAAlwMAAAAAAACEAAAAAQAIADAJAAAAAAAAGQAAAAAAAACQAAAAAQAGAEAAAAAA
AAAAIAAAAAAAAACXAAAAAQAGACAAAAAAAAAAIAAAAAAAAACeAAAAAQAIAJAJAAAAAAAAEQAAAAAA
AACqAAAAAQAGAGAAAAAAAAAAIAAAAAAAAACxAAAAAQAGAAAAAAAAAAAAIAAAAAAAAAC4AAAAAgAD
AEohAAAAAAAAmQAAAAAAAAC6BQAAAgADAOAIAAAAAAAA0AAAAAAAAADUBQAAAgADAMAJAAAAAAAA
6wAAAAAAAADtBQAAAgADAMAKAAAAAAAAIQEAAAAAAADPAAAAAgADAOMhAAAAAAAAFQAAAAAAAAAG
BgAAAgADAAAMAAAAAAAAoQAAAAAAAAAkBgAAAgADAMAMAAAAAAAA5gUAAAAAAADnAAAAAQAIAMAK
AAAAAAAA4AIAAAAAAABpBgAAAgADAPAeAAAAAAAABwIAAAAAAAD7AAAAAQAIAAAPAAAAAAAAaAAA
AAAAAAALAQAAAgADAPghAAAAAAAAnwAAAAAAAAA8BgAAAgADAMASAAAAAAAArgUAAAAAAAAiAQAA
AgADAJciAAAAAAAAuQAAAAAAAABOBgAAAgADAIAYAAAAAAAAWAYAAAAAAAAzAQAAAgADAFAjAAAA
AAAAJAAAAAAAAABNAQAAAQAIAGAEAAAAAAAAGQAAAAAAAABZAQAAAQAIAIAEAAAAAAAALAAAAAAA
AABjAQAAAQAIALAEAAAAAAAAFgAAAAAAAABvAQAAAQAIAOAEAAAAAAAALAAAAAAAAAB5AQAAAQAI
ABAFAAAAAAAADAAAAAAAAACFAQAAAQAIACAFAAAAAAAALAAAAAAAAACPAQAAAQAIAGAFAAAAAAAA
LAAAAAAAAACZAQAAAQAIAJAFAAAAAAAAFQAAAAAAAAClAQAAAQAIAMAFAAAAAAAALAAAAAAAAACv
AQAAAQAIAPAFAAAAAAAAFgAAAAAAAAC7AQAAAQAIACAGAAAAAAAALAAAAAAAAADFAQAAAQAIAGAG
AAAAAAAAIgAAAAAAAADRAQAAAQAIAKAGAAAAAAAALAAAAAAAAADbAQAAAQAIAOAGAAAAAAAALAAA
AAAAAADlAQAAAQAIABAHAAAAAAAAGgAAAAAAAADxAQAAAQAIAEAHAAAAAAAALAAAAAAAAAD7AQAA
AQAIAIAHAAAAAAAALAAAAAAAAAAFAgAAAQAIALAHAAAAAAAAGgAAAAAAAAARAgAAAQAIAOAHAAAA
AAAALAAAAAAAAAAbAgAAAQAIABAIAAAAAAAAEwAAAAAAAAAnAgAAAQAIAEAIAAAAAAAALAAAAAAA
AAAxAgAAAQAIAIAIAAAAAAAALAAAAAAAAAA7AgAAAQAIAMAIAAAAAAAALAAAAAAAAABFAgAAAQAI
AAAJAAAAAAAALAAAAAAAAABPAgAAAQAIAGAJAAAAAAAALAAAAAAAAABZAgAAAQAIALAJAAAAAAAA
EgAAAAAAAABlAgAAAQAIAOAJAAAAAAAALAAAAAAAAABvAgAAAQAIABAKAAAAAAAAEwAAAAAAAAB7
AgAAAQAIAEAKAAAAAAAALAAAAAAAAACFAgAAAQAQAAAAAAAAAAAADAAAAAAAAACdAgAAAQAQAAwA
AAAAAAAAMAAAAAAAAAC1AgAAAQAQADwAAAAAAAAAKAAAAAAAAADNAgAAAQAQAGQAAAAAAAAAFgAA
AAAAAADlAgAAAQARAAAAAAAAAAAACAAAAAAAAAAQAwAAAQATAAAAAAAAAAAACAAAAAAAAAA4AwAA
AQAIAEAOAAAAAAAAuAAAAAAAAAB7AwAAAQAIAIAKAAAAAAAAQAAAAAAAAABLAwAAAQAIAIAKAAAA
AAAAQAAAAAAAAACKAwAAAQAVAAAAAAAAAAAACAAAAAAAAACXAwAAAQAVAAgAAAAAAAAACAAAAAAA
AACkAwAAAQAVABAAAAAAAAAACAAAAAAAAACxAwAAAQAVABgAAAAAAAAACAAAAAAAAAC+AwAAAQAV
ACAAAAAAAAAACAAAAAAAAADLAwAAAQAVACgAAAAAAAAACAAAAAAAAADYAwAAAQAVADAAAAAAAAAA
CAAAAAAAAADlAwAAAQAVADgAAAAAAAAACAAAAAAAAADyAwAAAQAIACAOAAAAAAAAEAAAAAAAAAD/
AwAAAQAIABAOAAAAAAAAEAAAAAAAAAAMBAAAAQAIAPANAAAAAAAAGAAAAAAAAAAaBAAAAQAIANAN
AAAAAAAAGAAAAAAAAAAoBAAAAQAIAKANAAAAAAAAEAAAAAAAAAA1BAAAAQAIALANAAAAAAAAGAAA
AAAAAABDBAAAAQAVAEAAAAAAAAAACAAAAAAAAABQBAAAAQAVAEgAAAAAAAAACAAAAAAAAABdBAAA
AQAVAFAAAAAAAAAACAAAAAAAAABrBAAAAQAVAFgAAAAAAAAACAAAAAAAAAB5BAAAAQAVAGAAAAAA
AAAACAAAAAAAAACHBAAAAQAVAGgAAAAAAAAACAAAAAAAAACVBAAAAQAVAHAAAAAAAAAACAAAAAAA
AACjBAAAAQAVAHgAAAAAAAAACAAAAAAAAACxBAAAAQAVAIAAAAAAAAAACAAAAAAAAAC/BAAAAQAV
AIgAAAAAAAAACAAAAAAAAADNBAAAAgADAAAAAAAAAAAAEAAAAAAAAADgBAAAAgADAHAAAAAAAAAA
EAAAAAAAAAD3BAAAAgADANAAAAAAAAAAEAAAAAAAAAAWBQAAAgADAHABAAAAAAAAEAAAAAAAAAA5
BQAAAgADAPABAAAAAAAAEAAAAAAAAABOBQAAAgADABADAAAAAAAAEAAAAAAAAABhBQAAAgADAHAD
AAAAAAAAEAAAAAAAAAB5BQAAAgADAJAEAAAAAAAAEAAAAAAAAACcBQAAAgADACAFAAAAAAAAEAAA
AAAAAAC0BQAAAgADANAIAAAAAAAAEAAAAAAAAADOBQAAAgADALAJAAAAAAAAEAAAAAAAAADnBQAA
AgADALAKAAAAAAAAEAAAAAAAAAAABgAAAgADAPALAAAAAAAAEAAAAAAAAAAeBgAAAgADALAMAAAA
AAAAEAAAAAAAAAA2BgAAAgADALASAAAAAAAAEAAAAAAAAABIBgAAAgADAHAYAAAAAAAAEAAAAAAA
AABjBgAAAgADAOAeAAAAAAAAEAAAAAAAAAB3BgAAAQAQAHoAAAAAAAAAIwAAAAAAAACPBgAAAQAQ
AJ0AAAAAAAAAGwAAAAAAAACnBgAAAQAQALgAAAAAAAAAGgAAAAAAAAC/BgAAAQAQANIAAAAAAAAA
EQAAAAAAAAB3BgAAAQAQAOMAAAAAAAAADAAAAAAAAACPBgAAAQAQAO8AAAAAAAAAVQAAAAAAAADX
BgAAAQAkAAAAAAAAAAAAGAAAAAAAAADsBgAAAQAkABgAAAAAAAAAGAAAAAAAAAABBwAAAQAlAAAA
AAAAAAAAFAAAAAAAAAAMBwAAEAAAAAAAAAAAAAAAAAAAAAAAAAAfBwAAEAAAAAAAAAAAAAAAAAAA
AAAAAAA5BwAAEAAAAAAAAAAAAAAAAAAAAAAAAABWBwAAEAAAAAAAAAAAAAAAAAAAAAAAAABjBwAA
EAAAAAAAAAAAAAAAAAAAAAAAAAB2BwAAEAAAAAAAAAAAAAAAAAAAAAAAAACRBwAAEQAiAAAAAAAA
AAAAQAUAAAAAAADXCAAAEgAOABAAAAAAAAAAEAAAAAAAAACfBwAAEAAAAAAAAAAAAAAAAAAAAAAA
AACmBwAAEAAAAAAAAAAAAAAAAAAAAAAAAAC5BwAAEAAAAAAAAAAAAAAAAAAAAAAAAADaBwAAEAAA
AAAAAAAAAAAAAAAAAAAAAABaCAAAEgAMABAAAAAAAAAAIwAAAAAAAADlBwAAEAAAAAAAAAAAAAAA
AAAAAAAAAADtBwAAEAAAAAAAAAAAAAAAAAAAAAAAAAADCAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAQ
CAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAhCAAAEAAAAAAAAAAAAAAAAAAAAAAAAABACAAAEAAAAAAA
AAAAAAAAAAAAAAAAAABLCAAAEAAAAAAAAAAAAAAAAAAAAAAAAABUCAAAEgAMAAAAAAAAAAAAEAAA
AAAAAABmCAAAEAAAAAAAAAAAAAAAAAAAAAAAAAB7CAAAEAAAAAAAAAAAAAAAAAAAAAAAAACLCAAA
EAAAAAAAAAAAAAAAAAAAAAAAAACWCAAAEAAAAAAAAAAAAAAAAAAAAAAAAACqCAAAEAAAAAAAAAAA
AAAAAAAAAAAAAADBCAAAEAAAAAAAAAAAAAAAAAAAAAAAAADRCAAAEgAOAAAAAAAAAAAAEAAAAAAA
AADmCAAAEAAAAAAAAAAAAAAAAAAAAAAAAAD6CAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAECQAAEAAA
AAAAAAAAAAAAAAAAAAAAAAAXCQAAEAAAAAAAAAAAAAAAAAAAAAAAAAAoCQAAEAAAAAAAAAAAAAAA
AAAAAAAAAAA9CQAAEAAAAAAAAAAAAAAAAAAAAAAAAABYCQAAEAAAAAAAAAAAAAAAAAAAAAAAAABi
CQAAEAAAAAAAAAAAAAAAAAAAAAAAAACFCQAAEAAAAAAAAAAAAAAAAAAAAAAAAACSCQAAEAAAAAAA
AAAAAAAAAAAAAAAAAACrCQAAEAAAAAAAAAAAAAAAAAAAAAAAAAC1CQAAEAAAAAAAAAAAAAAAAAAA
AAAAAADACQAAEAAAAAAAAAAAAAAAAAAAAAAAAADSCQAAEAAAAAAAAAAAAAAAAAAAAAAAAADoCQAA
EAAAAAAAAAAAAAAAAAAAAAAAAAD3CQAAEAAAAAAAAAAAAAAAAAAAAAAAAAALCgAAEAAAAAAAAAAA
AAAAAAAAAAAAAAAXCgAAEAAAAAAAAAAAAAAAAAAAAAAAAAA4CgAAEAAAAAAAAAAAAAAAAAAAAAAA
AAA/CgAAEAAAAAAAAAAAAAAAAAAAAAAAAABMCgAAEAAAAAAAAAAAAAAAAAAAAAAAAABWCgAAEAAA
AAAAAAAAAAAAAAAAAAAAAAAAY3Jvc19lY19jZWNfZHJpdmVyX2luaXQAY3Jvc19lY19jZWNfZHJp
dmVyAGNyb3NfZWNfY2VjX3NldF9sb2dfYWRkci5jb2xkAGNyb3NfZWNfY2VjX2RyaXZlcl9leGl0
AGNyb3NfZWNfY2VjX2VjX2VuYWJsZS5pc3JhLjAuY29sZABfX2Z1bmNfXy4zMABfcnMuMjkAX3Jz
LjMxAF9fZnVuY19fLjI3AF9ycy4yNgBfcnMuMzIAY3Jvc19lY19jZWNfZXZlbnQuY29sZABjcm9z
X2VjX2NlY19yZW1vdmUuY29sZABjZWNfZG1pX21hdGNoX3RhYmxlAGNyb3NfZWNfY2VjX29wcwBj
cm9zX2VjX2NlY19wcm9iZS5jb2xkAGZtdF9yZWNvdmVyLmNvbGQAY3Jvc19lY19jZWNfdHJhbnNt
aXQuY29sZABfX2Z1bmNfXy41NwBfZW50cnkuNTYAX19mdW5jX18uNTUAX2VudHJ5LjU0AF9fZnVu
Y19fLjUzAF9lbnRyeS41MgBfZW50cnkuNTEAX19mdW5jX18uNTAAX2VudHJ5LjQ5AF9fZnVuY19f
LjQ4AF9lbnRyeS40NgBfX2Z1bmNfXy40NQBfZW50cnkuNDQAX2VudHJ5LjQzAF9fZnVuY19fLjQy
AF9lbnRyeS40MQBfZW50cnkuNDAAX19mdW5jX18uMzkAX2VudHJ5LjM4AF9fZnVuY19fLjM3AF9l
bnRyeS4zNgBfZW50cnkuMzUAX2VudHJ5LjM0AF9lbnRyeS4zMwBfZW50cnkuMjgAX19mdW5jX18u
MjUAX2VudHJ5LjI0AF9fZnVuY19fLjIzAF9lbnRyeS4yMgBfX1VOSVFVRV9JRF9tb2RpbmZvXzM2
OQBfX1VOSVFVRV9JRF9tb2RpbmZvXzM2OABfX1VOSVFVRV9JRF9tb2RpbmZvXzM2NwBfX1VOSVFV
RV9JRF9tb2RpbmZvXzM2NgBfX1VOSVFVRV9JRF9hZGRyZXNzYWJsZV9jbGVhbnVwX21vZHVsZV8z
NjUAX19VTklRVUVfSURfYWRkcmVzc2FibGVfaW5pdF9tb2R1bGVfMzY0AGNyb3NfZWNfY2VjX3Bt
X29wcwBfX21vZF9kZXZpY2VfdGFibGVfX2ttb2RfY3Jvc19lY19jZWNfX3BsYXRmb3JtX19jcm9z
X2VjX2NlY19pZABfZW50cnlfcHRyLjAAX2VudHJ5X3B0ci4xAF9lbnRyeV9wdHIuMgBfZW50cnlf
cHRyLjMAX2VudHJ5X3B0ci40AF9lbnRyeV9wdHIuNQBfZW50cnlfcHRyLjYAX2VudHJ5X3B0ci43
AHBvcnRfY19jb25ucwBwb3J0X2JfY29ubnMAcG9ydF9kYl9jb25ucwBwb3J0X2JhX2Nvbm5zAHBv
cnRfZF9jb25ucwBwb3J0X2FiX2Nvbm5zAF9lbnRyeV9wdHIuOABfZW50cnlfcHRyLjkAX2VudHJ5
X3B0ci4xMABfZW50cnlfcHRyLjExAF9lbnRyeV9wdHIuMTIAX2VudHJ5X3B0ci4xMwBfZW50cnlf
cHRyLjE0AF9lbnRyeV9wdHIuMTUAX2VudHJ5X3B0ci4xNgBfZW50cnlfcHRyLjE3AF9fcGZ4X2Zt
dF9jbGFpbWluZwBfX3BmeF9mcmVtb250X2NhbmNlbGVkAF9fcGZ4X2Nyb3NfZWNfY2VjX3NldF9s
b2dfYWRkcgBfX3BmeF9jcm9zX2VjX2NlY19yZWNlaXZlZF9tZXNzYWdlAF9fcGZ4X2ZyZW1vbnRf
c3RhdHVzAF9fcGZ4X2ZtdF9zY2hlZHVsZQBfX3BmeF9mbXRfbm90aWZ5LnBhcnQuMABfX3BmeF9j
cm9zX2VjX2NlY19lY19lbmFibGUuaXNyYS4wAF9fcGZ4X2Nyb3NfZWNfY2VjX2V2ZW50AF9fcGZ4
X2Nyb3NfZWNfY2VjX3N1c3BlbmQAX19wZnhfY3Jvc19lY19jZWNfcmVzdW1lAF9fcGZ4X2Nyb3Nf
ZWNfY2VjX3JlbW92ZQBfX3BmeF9jcm9zX2VjX2NlY19hZGFwX2VuYWJsZQBfX3BmeF9jcm9zX2Vj
X2NlY19wcm9iZQBfX3BmeF9mbXRfcmVjb3ZlcgBfX3BmeF9jcm9zX2VjX2NlY190cmFuc21pdABf
X3BmeF9mcmVtb250X3dhdGNoAF9fVU5JUVVFX0lEX21vZGluZm9fMzExAF9fVU5JUVVFX0lEX21v
ZGluZm9fMzEwAF9fVU5JUVVFX0lEX21vZGluZm9fMzA5AF9fVU5JUVVFX0lEX21vZGluZm9fMzA4
AF9fVU5JUVVFX0lEX25vdGVfMzA5AF9fVU5JUVVFX0lEX25vdGVfMzA4AG9yY19oZWFkZXIAY2Vj
X2RlbGV0ZV9hZGFwdGVyAGRldmljZV9zZXRfd2FrZXVwX2NhcGFibGUAY2VjX3RyYW5zbWl0X2F0
dGVtcHRfZG9uZV90cwBkZXZtX2ttYWxsb2MAX19tc2Vjc190b19qaWZmaWVzAHBsYXRmb3JtX2Ry
aXZlcl91bnJlZ2lzdGVyAF9fdGhpc19tb2R1bGUAbWVtY3B5AHVzbGVlcF9yYW5nZV9zdGF0ZQBi
bG9ja2luZ19ub3RpZmllcl9jaGFpbl9yZWdpc3RlcgBfX2ZlbnRyeV9fAF9wcmludGsAX19yZWZf
c3RhY2tfY2hrX2d1YXJkAF9fX3JhdGVsaW1pdABfX3N0YWNrX2Noa19mYWlsAGNlY19ub3RpZmll
cl9jZWNfYWRhcF9yZWdpc3RlcgBwdXRfZGV2aWNlAF9kZXZfZXJyAF9fcGZ4X2luaXRfbW9kdWxl
AGRldmljZV93YWtldXBfZW5hYmxlAGJ1c19maW5kX2RldmljZQBtdXRleF9sb2NrAG1vZF9kZWxh
eWVkX3dvcmtfb24AY2VjX3VucmVnaXN0ZXJfYWRhcHRlcgBfX2ZvcnRpZnlfcGFuaWMAX19wZnhf
Y2xlYW51cF9tb2R1bGUAY2FuY2VsX2RlbGF5ZWRfd29yawBfZGV2X3dhcm4AX194ODZfcmV0dXJu
X3RodW5rAGlycV9zZXRfaXJxX3dha2UAY2VjX2FsbG9jYXRlX2FkYXB0ZXIAX19wbGF0Zm9ybV9k
cml2ZXJfcmVnaXN0ZXIAZG1pX21hdGNoAGJsb2NraW5nX25vdGlmaWVyX2NoYWluX3VucmVnaXN0
ZXIAbXV0ZXhfdW5sb2NrAGNhbmNlbF9kZWxheWVkX3dvcmtfc3luYwBrdGltZV9nZXQAc2VxX3By
aW50ZgBkZXZpY2VfbWF0Y2hfbmFtZQBkZWxheWVkX3dvcmtfdGltZXJfZm4AdGltZXJfaW5pdF9r
ZXkAY2VjX3JlY2VpdmVkX21zZ190cwBjcm9zX2VjX2NtZABjZWNfbm90aWZpZXJfY2VjX2FkYXBf
dW5yZWdpc3RlcgBtc2xlZXAAcGNpX2J1c190eXBlAHN5c3RlbV93cQBjZWNfcmVnaXN0ZXJfYWRh
cHRlcgAAAAAAAAAAAAAAAAAAAQAAAAEAAAAAAAAAAAAAAAgAAAAAAAAAAQAAAAEAAABwAAAAAAAA
ABAAAAAAAAAAAQAAAAQAAAAAAAAAAAAAABgAAAAAAAAAAQAAAAEAAADQAAAAAAAAACAAAAAAAAAA
AQAAAAEAAABwAQAAAAAAACgAAAAAAAAAAQAAAAEAAADwAQAAAAAAADAAAAAAAAAAAQAAAAUAAAAA
AAAAAAAAADgAAAAAAAAAAQAAAAEAAAAQAwAAAAAAAEAAAAAAAAAAAQAAAAEAAABwAwAAAAAAAEgA
AAAAAAAAAQAAAAEAAACQBAAAAAAAAFAAAAAAAAAAAQAAAAEAAAAgBQAAAAAAAFgAAAAAAAAAAQAA
AAEAAADQCAAAAAAAAGAAAAAAAAAAAQAAAAEAAACwCQAAAAAAAGgAAAAAAAAAAQAAAAEAAACwCgAA
AAAAAHAAAAAAAAAAAQAAAAEAAADwCwAAAAAAAHgAAAAAAAAAAQAAAAEAAACwDAAAAAAAAIAAAAAA
AAAAAQAAAAEAAACwEgAAAAAAAIgAAAAAAAAAAQAAAAEAAABwGAAAAAAAAJAAAAAAAAAAAQAAAAEA
AADgHgAAAAAAABEAAAAAAAAABAAAAIwAAAD8/////////2QAAAAAAAAABAAAAJ8AAAD8////////
/2sAAAAAAAAABAAAAJ8AAAD8/////////4UAAAAAAAAABAAAAIwAAAD8/////////64AAAAAAAAA
BAAAAJ8AAAD8/////////8AAAAAAAAAABAAAAJ8AAAD8/////////+UAAAAAAAAABAAAAIwAAAD8
//////////sAAAAAAAAAAgAAAI8AAAD8/////////zUBAAAAAAAABAAAAK0AAAD8/////////z4B
AAAAAAAAAgAAAAEAAADzIAAAAAAAAE0BAAAAAAAAAgAAAI8AAAD8/////////1kBAAAAAAAABAAA
AJ8AAAD8/////////14BAAAAAAAABAAAAJEAAAD8/////////4EBAAAAAAAABAAAAIwAAAD8////
/////9MBAAAAAAAABAAAAIkAAAD8/////////9wBAAAAAAAABAAAAKcAAAD8/////////+wBAAAA
AAAABAAAAKwAAAD8/////////wUCAAAAAAAABAAAAIwAAAD8/////////xoCAAAAAAAABAAAAJ8A
AAD8/////////2oCAAAAAAAACwAAAAMAAAAoAgAAAAAAAH0CAAAAAAAABAAAAKgAAAD8////////
/74CAAAAAAAABAAAAKcAAAD8/////////yEDAAAAAAAABAAAAIwAAAD8/////////0IDAAAAAAAA
BAAAAIUAAAD8/////////0kDAAAAAAAAAgAAALEAAAD8/////////14DAAAAAAAABAAAAJkAAAD8
/////////2MDAAAAAAAABAAAAJ8AAAD8/////////4EDAAAAAAAABAAAAIwAAAD8/////////6kD
AAAAAAAABAAAAJgAAAD8/////////xcEAAAAAAAABAAAAKUAAAD8/////////0sEAAAAAAAABAAA
AJ0AAAD8/////////1MEAAAAAAAABAAAAKUAAAD8/////////1gEAAAAAAAABAAAAKcAAAD8////
/////2cEAAAAAAAABAAAAIMAAAD8/////////30EAAAAAAAABAAAAJ8AAAD8/////////6EEAAAA
AAAABAAAAIwAAAD8/////////78EAAAAAAAAAgAAAI8AAAD8/////////+oEAAAAAAAABAAAAK0A
AAD8//////////MEAAAAAAAAAgAAAAEAAAASIQAAAAAAAAIFAAAAAAAAAgAAAI8AAAD8////////
/w8FAAAAAAAABAAAAJ8AAAD8/////////xQFAAAAAAAABAAAAJEAAAD8/////////zUFAAAAAAAA
BAAAAIwAAAD8/////////0EFAAAAAAAAAgAAAI8AAAD8/////////2kFAAAAAAAAAgAAAI8AAAD8
/////////3sFAAAAAAAABAAAAJ8AAAD8/////////68FAAAAAAAAAgAAAAEAAABvIQAAAAAAACAH
AAAAAAAABAAAAK0AAAD8/////////00HAAAAAAAACwAAAAMAAAAwCQAAAAAAAFQHAAAAAAAACwAA
AAIAAABAAAAAAAAAAFwHAAAAAAAABAAAAJAAAAD8/////////2cHAAAAAAAAAgAAAAEAAAChIQAA
AAAAAIcHAAAAAAAACwAAAAMAAAAwCQAAAAAAAI4HAAAAAAAACwAAAAIAAAAgAAAAAAAAAJYHAAAA
AAAABAAAAJAAAAD8/////////6YHAAAAAAAAAgAAAAEAAACHIQAAAAAAAK0HAAAAAAAACwAAAAMA
AACQCQAAAAAAALQHAAAAAAAACwAAAAIAAABgAAAAAAAAAMEHAAAAAAAABAAAAJAAAAD8////////
/9YHAAAAAAAAAgAAAAEAAADKIQAAAAAAAO0HAAAAAAAABAAAAIoAAAD8/////////wAIAAAAAAAA
BAAAAKcAAAD8/////////xIIAAAAAAAABAAAAIMAAAD8/////////ykIAAAAAAAABAAAAKcAAAD8
/////////zsIAAAAAAAABAAAAIMAAAD8/////////30IAAAAAAAACwAAAAMAAAAwCQAAAAAAAIQI
AAAAAAAACwAAAAIAAAAAAAAAAAAAAIkIAAAAAAAABAAAAJAAAAD8/////////5EIAAAAAAAAAgAA
AAEAAABGIQAAAAAAAMMIAAAAAAAABAAAAJEAAAD8/////////+UIAAAAAAAABAAAAIwAAAD8////
/////zYJAAAAAAAABAAAAJgAAAD8/////////1IJAAAAAAAABAAAAKUAAAD8/////////1sJAAAA
AAAABAAAAKYAAAD8/////////5cJAAAAAAAABAAAAKAAAAD8/////////6wJAAAAAAAABAAAAJ8A
AAD8/////////8UJAAAAAAAABAAAAIwAAAD8//////////MJAAAAAAAABAAAAKAAAAD8////////
/zMKAAAAAAAABAAAAJgAAAD8/////////2UKAAAAAAAAAgAAALEAAAD8/////////3gKAAAAAAAA
BAAAAJkAAAD8/////////4AKAAAAAAAABAAAAKUAAAD8/////////6cKAAAAAAAABAAAAJ8AAAD8
/////////8UKAAAAAAAABAAAAIwAAAD8//////////AKAAAAAAAABAAAAKQAAAD8//////////gK
AAAAAAAAAgAAAAEAAADfIQAAAAAAAEALAAAAAAAABAAAAJgAAAD8/////////4cLAAAAAAAABAAA
AJ0AAAD8/////////48LAAAAAAAABAAAAKUAAAD8/////////5gLAAAAAAAABAAAAKYAAAD8////
/////6kLAAAAAAAABAAAAK4AAAD8/////////7ILAAAAAAAABAAAAJoAAAD8/////////90LAAAA
AAAABAAAAJ8AAAD8/////////wUMAAAAAAAABAAAAIwAAAD8/////////00MAAAAAAAABAAAAJ8A
AAD8/////////5AMAAAAAAAABAAAAJ0AAAD8/////////8UMAAAAAAAABAAAAIwAAAD8////////
/9UMAAAAAAAACwAAAAMAAADACgAAAAAAAPQMAAAAAAAAAgAAAI8AAAD8/////////zUNAAAAAAAA
BAAAAKMAAAD8/////////0cNAAAAAAAABAAAAKMAAAD8/////////1YNAAAAAAAACwAAAKkAAAAA
AAAAAAAAAF8NAAAAAAAACwAAALAAAAAAAAAAAAAAAGcNAAAAAAAACwAAAAMAAADQCgAAAAAAAHIN
AAAAAAAABAAAAJcAAAD8/////////4oNAAAAAAAABAAAAJMAAAD8/////////6MNAAAAAAAACwAA
AAMAAADYCgAAAAAAALoNAAAAAAAABAAAAIQAAAD8/////////+QNAAAAAAAABAAAAIIAAAD8////
/////+wNAAAAAAAABAAAAJYAAAD8/////////woOAAAAAAAABAAAAIoAAAD8/////////yUOAAAA
AAAABAAAAK0AAAD8/////////14OAAAAAAAAAgAAAAEAAABDIgAAAAAAAGkOAAAAAAAAAgAAAAEA
AABhIgAAAAAAAHMOAAAAAAAACwAAAAMAAACXAAAAAAAAAH0OAAAAAAAABAAAAKMAAAD8////////
/74OAAAAAAAABAAAAK0AAAD8/////////8sOAAAAAAAAAgAAAAEAAAAPIgAAAAAAAA8PAAAAAAAA
BAAAALIAAAD8/////////z4PAAAAAAAABAAAAIQAAAD8/////////2UPAAAAAAAACwAAAKoAAAAA
AAAAAAAAAHoPAAAAAAAACwAAAAEAAADwHgAAAAAAAI8PAAAAAAAABAAAAKsAAAD8/////////7cP
AAAAAAAACwAAAAMAAAClAAAAAAAAAL4PAAAAAAAACwAAAAMAAAAADwAAAAAAAMMPAAAAAAAABAAA
AKEAAAD8/////////+UPAAAAAAAAAgAAAAEAAAAmIgAAAAAAAPEPAAAAAAAABAAAAJIAAAD8////
/////yEQAAAAAAAABAAAAJgAAAD8/////////3IQAAAAAAAABAAAAJ0AAAD8/////////3oQAAAA
AAAABAAAAKUAAAD8/////////4MQAAAAAAAABAAAAKYAAAD8/////////4wQAAAAAAAABAAAAIEA
AAD8/////////8UQAAAAAAAABAAAAJgAAAD8/////////xARAAAAAAAABAAAAJ0AAAD8////////
/xgRAAAAAAAABAAAAKUAAAD8/////////yERAAAAAAAABAAAAKYAAAD8/////////zIRAAAAAAAA
BAAAAK4AAAD8/////////zsRAAAAAAAABAAAAJoAAAD8/////////2QRAAAAAAAAAgAAAI8AAAD8
/////////48RAAAAAAAABAAAAJ8AAAD8/////////5YRAAAAAAAACwAAAAMAAACdAAAAAAAAAKAR
AAAAAAAABAAAAKMAAAD8/////////8MRAAAAAAAAAgAAAAEAAAD0IQAAAAAAANsRAAAAAAAACwAA
AAMAAACXAAAAAAAAAOURAAAAAAAABAAAAKMAAAD8//////////QRAAAAAAAACwAAAAMAAACdAAAA
AAAAAP4RAAAAAAAABAAAAKMAAAD8/////////x0SAAAAAAAABAAAAK4AAAD8/////////zQSAAAA
AAAACwAAAAEAAAAwBQAAAAAAAEQSAAAAAAAABAAAAIsAAAD8/////////1QSAAAAAAAAAgAAAAEA
AAB/IgAAAAAAAH4SAAAAAAAABAAAAJEAAAD8/////////5USAAAAAAAACwAAAAMAAADgAgAAAAAA
AJ0SAAAAAAAABAAAAJ4AAAD8/////////8ESAAAAAAAABAAAAIwAAAD8/////////+kSAAAAAAAA
BAAAAKcAAAD8/////////7cTAAAAAAAAAgAAALEAAAD8/////////+ETAAAAAAAABAAAAJkAAAD8
/////////wgUAAAAAAAABAAAAJ8AAAD8/////////wkVAAAAAAAABAAAAJ0AAAD8/////////4MV
AAAAAAAABAAAAJgAAAD8/////////7sVAAAAAAAABAAAAKUAAAD8/////////3IWAAAAAAAABAAA
AJ0AAAD8/////////7gWAAAAAAAAAgAAALEAAAD8/////////+IWAAAAAAAABAAAAJkAAAD8////
/////+IXAAAAAAAABAAAAKUAAAD8//////////YXAAAAAAAABAAAAKcAAAD8/////////yIYAAAA
AAAAAgAAAAEAAACTIgAAAAAAACcYAAAAAAAAAgAAAAEAAAAUIwAAAAAAAIUYAAAAAAAABAAAAIwA
AAD8/////////7oYAAAAAAAAAgAAAI8AAAD8/////////xYaAAAAAAAABAAAAKcAAAD8////////
/2waAAAAAAAAAgAAAAEAAABMIwAAAAAAAHgaAAAAAAAABAAAAIkAAAD8/////////5QaAAAAAAAA
BAAAAK0AAAD8/////////50aAAAAAAAABAAAAKcAAAD8/////////2sbAAAAAAAAAgAAAI8AAAD8
/////////40bAAAAAAAABAAAAJ8AAAD8/////////6IbAAAAAAAAAgAAAAEAAABeIwAAAAAAAK4b
AAAAAAAABAAAAIkAAAD8/////////9IbAAAAAAAABAAAAK0AAAD8/////////08cAAAAAAAACwAA
AAMAAAAoBAAAAAAAAFgcAAAAAAAABAAAAJQAAAD8/////////4IcAAAAAAAABAAAAKcAAAD8////
/////8McAAAAAAAABAAAAIoAAAD8/////////+QcAAAAAAAABAAAAK8AAAD8/////////y4dAAAA
AAAABAAAAJ0AAAD8/////////zMdAAAAAAAABAAAAKcAAAD8/////////4EdAAAAAAAABAAAAIoA
AAD8/////////7gdAAAAAAAABAAAAKcAAAD8/////////+sdAAAAAAAABAAAAKcAAAD8////////
/zMeAAAAAAAAAgAAALEAAAD8/////////zgeAAAAAAAABAAAAJkAAAD8/////////5seAAAAAAAA
AgAAALEAAAD8/////////6ceAAAAAAAABAAAAJkAAAD8/////////9QeAAAAAAAABAAAAJEAAAD8
//////////UeAAAAAAAABAAAAIwAAAD8/////////w4fAAAAAAAABAAAAJgAAAD8/////////xcf
AAAAAAAABAAAAKcAAAD8/////////1YgAAAAAAAABAAAAJ0AAAD8/////////4QgAAAAAAAAAgAA
ALEAAAD8/////////5YgAAAAAAAABAAAAJkAAAD8/////////6kgAAAAAAAABAAAAKUAAAD8////
/////64gAAAAAAAABAAAAKcAAAD8/////////74gAAAAAAAABAAAAIMAAAD8/////////84gAAAA
AAAABAAAAJgAAAD8//////////MgAAAAAAAABAAAAKUAAAD8/////////wAhAAAAAAAACwAAAAMA
AAD4AQAAAAAAAAkhAAAAAAAABAAAAJQAAAD8/////////xIhAAAAAAAAAgAAAAEAAABAAQAAAAAA
ABwhAAAAAAAACwAAAAMAAAAMAAAAAAAAACchAAAAAAAACwAAAAMAAAAPAAAAAAAAADIhAAAAAAAA
CwAAAAMAAAATAAAAAAAAAD0hAAAAAAAABAAAAJQAAAD8/////////0YhAAAAAAAAAgAAAAEAAAD1
BAAAAAAAAFEhAAAAAAAACwAAAAMAAABjAAAAAAAAAFYhAAAAAAAABAAAAJ4AAAD8/////////28h
AAAAAAAAAgAAAAEAAACEBQAAAAAAAH0hAAAAAAAACwAAAAMAAACQAgAAAAAAAIIhAAAAAAAABAAA
AJQAAAD8/////////4chAAAAAAAAAgAAAAEAAACEBQAAAAAAAJchAAAAAAAACwAAAAMAAABGAAAA
AAAAAJwhAAAAAAAABAAAAJ4AAAD8/////////6EhAAAAAAAAAgAAAAEAAADbBgAAAAAAAKwhAAAA
AAAACwAAAAMAAAAxAAAAAAAAALEhAAAAAAAABAAAAJQAAAD8/////////8ohAAAAAAAAAgAAAAEA
AACEBQAAAAAAANUhAAAAAAAACwAAAAMAAABoAgAAAAAAANohAAAAAAAABAAAAJQAAAD8////////
/98hAAAAAAAAAgAAAAEAAACEBQAAAAAAAOohAAAAAAAACwAAAAMAAADAAgAAAAAAAO8hAAAAAAAA
BAAAAJQAAAD8//////////QhAAAAAAAAAgAAAAEAAAD4CgAAAAAAAP8hAAAAAAAACwAAAAMAAABg
AwAAAAAAAAoiAAAAAAAABAAAAJQAAAD8/////////w8iAAAAAAAAAgAAAAEAAABXEQAAAAAAABwi
AAAAAAAACwAAAAMAAAAwAwAAAAAAACEiAAAAAAAABAAAAJQAAAD8/////////yYiAAAAAAAAAgAA
AAEAAABXEQAAAAAAADAiAAAAAAAACwAAAAMAAACxAAAAAAAAAD4iAAAAAAAABAAAAJQAAAD8////
/////0MiAAAAAAAAAgAAAAEAAAAEEAAAAAAAAE0iAAAAAAAACwAAAAMAAAB/AAAAAAAAAFwiAAAA
AAAABAAAAJQAAAD8/////////2EiAAAAAAAAAgAAAAEAAABXEQAAAAAAAGsiAAAAAAAACwAAAAMA
AAAQAwAAAAAAAHoiAAAAAAAABAAAAJQAAAD8/////////38iAAAAAAAAAgAAAAEAAABXEQAAAAAA
AIYiAAAAAAAACwAAAAMAAADGAAAAAAAAAI4iAAAAAAAABAAAAJQAAAD8/////////5MiAAAAAAAA
AgAAAAEAAACREAAAAAAAAJoiAAAAAAAACwAAAAMAAADjAAAAAAAAAKoiAAAAAAAACwAAAAMAAACY
AwAAAAAAALIiAAAAAAAABAAAAI4AAAD8/////////90iAAAAAAAAAgAAAAEAAAAcAwAAAAAAAPci
AAAAAAAACwAAAAMAAADgAwAAAAAAABQjAAAAAAAABAAAAI4AAAD8/////////x4jAAAAAAAACwAA
AAMAAADxAAAAAAAAACUjAAAAAAAACwAAAAMAAADrAAAAAAAAAD0jAAAAAAAAAgAAAAEAAADrEwAA
AAAAAEwjAAAAAAAAAgAAAAEAAADrEwAAAAAAAF4jAAAAAAAABAAAAJsAAAD8/////////3AjAAAA
AAAABAAAAJsAAAD8/////////4AAAAAAAAAAAQAAAAEAAADADAAAAAAAAIgAAAAAAAAAAQAAAAEA
AADACgAAAAAAAKgAAAAAAAAAAQAAAAMAAAClAAAAAAAAACABAAAAAAAAAQAAAAMAAABADgAAAAAA
AEABAAAAAAAAAQAAAAMAAACACgAAAAAAAIAEAAAAAAAAAQAAAAMAAAD4AQAAAAAAAIgEAAAAAAAA
AQAAAAMAAABgBAAAAAAAAJAEAAAAAAAAAQAAAAMAAAD2AAAAAAAAAJwEAAAAAAAAAQAAAAMAAAAE
AQAAAAAAAKQEAAAAAAAAAQAAAAMAAAAHAQAAAAAAAOAEAAAAAAAAAQAAAAMAAAATAAAAAAAAAOgE
AAAAAAAAAQAAAAMAAACwBAAAAAAAAPAEAAAAAAAAAQAAAAMAAAD2AAAAAAAAAPwEAAAAAAAAAQAA
AAMAAAAEAQAAAAAAAAQFAAAAAAAAAQAAAAMAAAAHAQAAAAAAACAFAAAAAAAAAQAAAAMAAACYAwAA
AAAAACgFAAAAAAAAAQAAAAMAAAAQBQAAAAAAADAFAAAAAAAAAQAAAAMAAAAPAQAAAAAAAGAFAAAA
AAAAAQAAAAMAAADgAwAAAAAAAGgFAAAAAAAAAQAAAAMAAAAQBQAAAAAAAHAFAAAAAAAAAQAAAAMA
AAAPAQAAAAAAAMAFAAAAAAAAAQAAAAMAAAAoBAAAAAAAAMgFAAAAAAAAAQAAAAMAAACQBQAAAAAA
ANAFAAAAAAAAAQAAAAMAAAD2AAAAAAAAANwFAAAAAAAAAQAAAAMAAAAEAQAAAAAAAOQFAAAAAAAA
AQAAAAMAAAAHAQAAAAAAACAGAAAAAAAAAQAAAAMAAACxAAAAAAAAACgGAAAAAAAAAQAAAAMAAADw
BQAAAAAAADAGAAAAAAAAAQAAAAMAAAD2AAAAAAAAADwGAAAAAAAAAQAAAAMAAAAEAQAAAAAAAEQG
AAAAAAAAAQAAAAMAAAAHAQAAAAAAAKAGAAAAAAAAAQAAAAMAAAAwAwAAAAAAAKgGAAAAAAAAAQAA
AAMAAABgBgAAAAAAALAGAAAAAAAAAQAAAAMAAAD2AAAAAAAAALwGAAAAAAAAAQAAAAMAAAAEAQAA
AAAAAMQGAAAAAAAAAQAAAAMAAAAHAQAAAAAAAOAGAAAAAAAAAQAAAAMAAABgAwAAAAAAAOgGAAAA
AAAAAQAAAAMAAABgBgAAAAAAAPAGAAAAAAAAAQAAAAMAAAD2AAAAAAAAAPwGAAAAAAAAAQAAAAMA
AAAEAQAAAAAAAAQHAAAAAAAAAQAAAAMAAAAHAQAAAAAAAEAHAAAAAAAAAQAAAAMAAAB/AAAAAAAA
AEgHAAAAAAAAAQAAAAMAAAAQBwAAAAAAAFAHAAAAAAAAAQAAAAMAAAD2AAAAAAAAAFwHAAAAAAAA
AQAAAAMAAAAEAQAAAAAAAGQHAAAAAAAAAQAAAAMAAAAHAQAAAAAAAIAHAAAAAAAAAQAAAAMAAAAQ
AwAAAAAAAIgHAAAAAAAAAQAAAAMAAAAQBwAAAAAAAJAHAAAAAAAAAQAAAAMAAAD2AAAAAAAAAJwH
AAAAAAAAAQAAAAMAAAAEAQAAAAAAAKQHAAAAAAAAAQAAAAMAAAAHAQAAAAAAAOAHAAAAAAAAAQAA
AAMAAADgAgAAAAAAAOgHAAAAAAAAAQAAAAMAAACwBwAAAAAAAPAHAAAAAAAAAQAAAAMAAAD2AAAA
AAAAAPwHAAAAAAAAAQAAAAMAAAAZAQAAAAAAAAQIAAAAAAAAAQAAAAMAAAAHAQAAAAAAAEAIAAAA
AAAAAQAAAAMAAACQAgAAAAAAAEgIAAAAAAAAAQAAAAMAAAAQCAAAAAAAAFAIAAAAAAAAAQAAAAMA
AAD2AAAAAAAAAFwIAAAAAAAAAQAAAAMAAAAEAQAAAAAAAGQIAAAAAAAAAQAAAAMAAAAHAQAAAAAA
AIAIAAAAAAAAAQAAAAMAAAAxAAAAAAAAAIgIAAAAAAAAAQAAAAMAAAAwCQAAAAAAAJAIAAAAAAAA
AQAAAAMAAAD2AAAAAAAAAJwIAAAAAAAAAQAAAAMAAAAEAQAAAAAAAKQIAAAAAAAAAQAAAAMAAAAH
AQAAAAAAAMAIAAAAAAAAAQAAAAMAAABGAAAAAAAAAMgIAAAAAAAAAQAAAAMAAAAwCQAAAAAAANAI
AAAAAAAAAQAAAAMAAAD2AAAAAAAAANwIAAAAAAAAAQAAAAMAAAAZAQAAAAAAAOQIAAAAAAAAAQAA
AAMAAAAHAQAAAAAAAAAJAAAAAAAAAQAAAAMAAABjAAAAAAAAAAgJAAAAAAAAAQAAAAMAAAAwCQAA
AAAAABAJAAAAAAAAAQAAAAMAAAD2AAAAAAAAABwJAAAAAAAAAQAAAAMAAAAZAQAAAAAAACQJAAAA
AAAAAQAAAAMAAAAHAQAAAAAAAGAJAAAAAAAAAQAAAAMAAABoAgAAAAAAAGgJAAAAAAAAAQAAAAMA
AACQCQAAAAAAAHAJAAAAAAAAAQAAAAMAAAD2AAAAAAAAAHwJAAAAAAAAAQAAAAMAAAAEAQAAAAAA
AIQJAAAAAAAAAQAAAAMAAAAHAQAAAAAAAOAJAAAAAAAAAQAAAAMAAADGAAAAAAAAAOgJAAAAAAAA
AQAAAAMAAACwCQAAAAAAAPAJAAAAAAAAAQAAAAMAAAD2AAAAAAAAAPwJAAAAAAAAAQAAAAMAAAAE
AQAAAAAAAAQKAAAAAAAAAQAAAAMAAAAHAQAAAAAAAEAKAAAAAAAAAQAAAAMAAADAAgAAAAAAAEgK
AAAAAAAAAQAAAAMAAAAQCgAAAAAAAFAKAAAAAAAAAQAAAAMAAAD2AAAAAAAAAFwKAAAAAAAAAQAA
AAMAAAAEAQAAAAAAAGQKAAAAAAAAAQAAAAMAAAAHAQAAAAAAAMAKAAAAAAAAAQAAAAMAAAAcAQAA
AAAAAMgKAAAAAAAAAQAAAAMAAAAgAQAAAAAAANAKAAAAAAAAAQAAAAMAAAAmAQAAAAAAANgKAAAA
AAAAAQAAAAMAAAAgDgAAAAAAAOAKAAAAAAAAAQAAAAMAAAAzAQAAAAAAAOgKAAAAAAAAAQAAAAMA
AAA3AQAAAAAAAPAKAAAAAAAAAQAAAAMAAAAmAQAAAAAAAPgKAAAAAAAAAQAAAAMAAAAgDgAAAAAA
AAALAAAAAAAAAQAAAAMAAACXAAAAAAAAAAgLAAAAAAAAAQAAAAMAAACdAAAAAAAAABALAAAAAAAA
AQAAAAMAAAAmAQAAAAAAABgLAAAAAAAAAQAAAAMAAAAgDgAAAAAAACALAAAAAAAAAQAAAAMAAAA7
AQAAAAAAACgLAAAAAAAAAQAAAAMAAABCAQAAAAAAADALAAAAAAAAAQAAAAMAAABHAQAAAAAAADgL
AAAAAAAAAQAAAAMAAAAQDgAAAAAAAEALAAAAAAAAAQAAAAMAAAA7AQAAAAAAAEgLAAAAAAAAAQAA
AAMAAABUAQAAAAAAAFALAAAAAAAAAQAAAAMAAABHAQAAAAAAAFgLAAAAAAAAAQAAAAMAAAAQDgAA
AAAAAGALAAAAAAAAAQAAAAMAAAA7AQAAAAAAAGgLAAAAAAAAAQAAAAMAAABaAQAAAAAAAHALAAAA
AAAAAQAAAAMAAABHAQAAAAAAAHgLAAAAAAAAAQAAAAMAAAAQDgAAAAAAAIALAAAAAAAAAQAAAAMA
AAA7AQAAAAAAAIgLAAAAAAAAAQAAAAMAAABfAQAAAAAAAJALAAAAAAAAAQAAAAMAAABHAQAAAAAA
AJgLAAAAAAAAAQAAAAMAAAAQDgAAAAAAAKALAAAAAAAAAQAAAAMAAAA7AQAAAAAAAKgLAAAAAAAA
AQAAAAMAAABlAQAAAAAAALALAAAAAAAAAQAAAAMAAABHAQAAAAAAALgLAAAAAAAAAQAAAAMAAAAQ
DgAAAAAAAMALAAAAAAAAAQAAAAMAAAA7AQAAAAAAAMgLAAAAAAAAAQAAAAMAAABsAQAAAAAAANAL
AAAAAAAAAQAAAAMAAABHAQAAAAAAANgLAAAAAAAAAQAAAAMAAAAQDgAAAAAAAOALAAAAAAAAAQAA
AAMAAAA7AQAAAAAAAOgLAAAAAAAAAQAAAAMAAABzAQAAAAAAAPALAAAAAAAAAQAAAAMAAABHAQAA
AAAAAPgLAAAAAAAAAQAAAAMAAAAQDgAAAAAAAAAMAAAAAAAAAQAAAAMAAAA7AQAAAAAAAAgMAAAA
AAAAAQAAAAMAAAB7AQAAAAAAABAMAAAAAAAAAQAAAAMAAABHAQAAAAAAABgMAAAAAAAAAQAAAAMA
AAAQDgAAAAAAACAMAAAAAAAAAQAAAAMAAAA7AQAAAAAAACgMAAAAAAAAAQAAAAMAAACCAQAAAAAA
ADAMAAAAAAAAAQAAAAMAAABHAQAAAAAAADgMAAAAAAAAAQAAAAMAAADwDQAAAAAAAEAMAAAAAAAA
AQAAAAMAAAA7AQAAAAAAAEgMAAAAAAAAAQAAAAMAAACIAQAAAAAAAFAMAAAAAAAAAQAAAAMAAABH
AQAAAAAAAFgMAAAAAAAAAQAAAAMAAADQDQAAAAAAAGAMAAAAAAAAAQAAAAMAAAA7AQAAAAAAAGgM
AAAAAAAAAQAAAAMAAACVAQAAAAAAAHAMAAAAAAAAAQAAAAMAAABHAQAAAAAAAHgMAAAAAAAAAQAA
AAMAAACgDQAAAAAAAIAMAAAAAAAAAQAAAAMAAAA7AQAAAAAAAIgMAAAAAAAAAQAAAAMAAACaAQAA
AAAAAJAMAAAAAAAAAQAAAAMAAABHAQAAAAAAAJgMAAAAAAAAAQAAAAMAAADwDQAAAAAAAKAMAAAA
AAAAAQAAAAMAAAA7AQAAAAAAAKgMAAAAAAAAAQAAAAMAAACiAQAAAAAAALAMAAAAAAAAAQAAAAMA
AABHAQAAAAAAALgMAAAAAAAAAQAAAAMAAADwDQAAAAAAAMAMAAAAAAAAAQAAAAMAAAA7AQAAAAAA
AMgMAAAAAAAAAQAAAAMAAACnAQAAAAAAANAMAAAAAAAAAQAAAAMAAABHAQAAAAAAANgMAAAAAAAA
AQAAAAMAAADwDQAAAAAAAOAMAAAAAAAAAQAAAAMAAAA7AQAAAAAAAOgMAAAAAAAAAQAAAAMAAACs
AQAAAAAAAPAMAAAAAAAAAQAAAAMAAABHAQAAAAAAAPgMAAAAAAAAAQAAAAMAAACwDQAAAAAAAAAN
AAAAAAAAAQAAAAMAAAA7AQAAAAAAAAgNAAAAAAAAAQAAAAMAAACyAQAAAAAAABANAAAAAAAAAQAA
AAMAAABHAQAAAAAAABgNAAAAAAAAAQAAAAMAAAAQDgAAAAAAACANAAAAAAAAAQAAAAMAAAA7AQAA
AAAAACgNAAAAAAAAAQAAAAMAAAC4AQAAAAAAADANAAAAAAAAAQAAAAMAAABHAQAAAAAAADgNAAAA
AAAAAQAAAAMAAAAQDgAAAAAAAEANAAAAAAAAAQAAAAMAAAA7AQAAAAAAAEgNAAAAAAAAAQAAAAMA
AAC/AQAAAAAAAFANAAAAAAAAAQAAAAMAAABHAQAAAAAAAFgNAAAAAAAAAQAAAAMAAAAQDgAAAAAA
AGANAAAAAAAAAQAAAAMAAAA7AQAAAAAAAGgNAAAAAAAAAQAAAAMAAADFAQAAAAAAAHANAAAAAAAA
AQAAAAMAAABHAQAAAAAAAHgNAAAAAAAAAQAAAAMAAACwDQAAAAAAAIANAAAAAAAAAQAAAAMAAAAc
AQAAAAAAAIgNAAAAAAAAAQAAAAMAAAAgAQAAAAAAAJANAAAAAAAAAQAAAAMAAADNAQAAAAAAAJgN
AAAAAAAAAQAAAAMAAAAgDgAAAAAAAKANAAAAAAAAAQAAAAMAAADaAQAAAAAAALANAAAAAAAAAQAA
AAMAAADhAQAAAAAAALgNAAAAAAAAAQAAAAMAAADoAQAAAAAAANANAAAAAAAAAQAAAAMAAADoAQAA
AAAAANgNAAAAAAAAAQAAAAMAAADhAQAAAAAAAPANAAAAAAAAAQAAAAMAAADaAQAAAAAAAPgNAAAA
AAAAAQAAAAMAAADoAQAAAAAAABAOAAAAAAAAAQAAAAMAAADoAQAAAAAAACAOAAAAAAAAAQAAAAMA
AADvAQAAAAAAAFAOAAAAAAAAAQAAAAEAAADgCAAAAAAAAFgOAAAAAAAAAQAAAAEAAADACQAAAAAA
AGAOAAAAAAAAAQAAAAEAAADgCAAAAAAAAGgOAAAAAAAAAQAAAAEAAADACQAAAAAAAHAOAAAAAAAA
AQAAAAEAAADgCAAAAAAAAHgOAAAAAAAAAQAAAAEAAADACQAAAAAAAAAPAAAAAAAAAQAAAAEAAAAA
DAAAAAAAABgPAAAAAAAAAQAAAAEAAADgAAAAAAAAACgPAAAAAAAAAQAAAAEAAACAGAAAAAAAADAP
AAAAAAAAAQAAAAEAAACAAAAAAAAAADgPAAAAAAAAAQAAAAEAAAAAAgAAAAAAAAAAAAAAAAAAAQAA
AAEAAAAQAAAAAAAAAAgAAAAAAAAAAQAAAAEAAACEAAAAAAAAABAAAAAAAAAAAQAAAAQAAAAUAAAA
AAAAABgAAAAAAAAAAQAAAAEAAADkAAAAAAAAACAAAAAAAAAAAQAAAAEAAACAAQAAAAAAACgAAAAA
AAAAAQAAAAEAAAAEAgAAAAAAADAAAAAAAAAAAQAAAAEAAAAgAwAAAAAAADgAAAAAAAAAAQAAAAEA
AACAAwAAAAAAAEAAAAAAAAAAAQAAAAEAAACgBAAAAAAAAEgAAAAAAAAAAQAAAAEAAAA0BQAAAAAA
AFAAAAAAAAAAAQAAAAEAAADkCAAAAAAAAFgAAAAAAAAAAQAAAAEAAADECQAAAAAAAGAAAAAAAAAA
AQAAAAEAAADECgAAAAAAAGgAAAAAAAAAAQAAAAEAAAAEDAAAAAAAAHAAAAAAAAAAAQAAAAEAAADE
DAAAAAAAAHgAAAAAAAAAAQAAAAEAAADAEgAAAAAAAIAAAAAAAAAAAQAAAAEAAACEGAAAAAAAAIgA
AAAAAAAAAQAAAAEAAAD0HgAAAAAAABUAAAAAAAAABAAAAIwAAAD8/////////xwAAAAAAAAACwAA
AAMAAAAAAAAAAAAAACMAAAAAAAAACwAAAIcAAAAAAAAAAAAAACoAAAAAAAAACwAAAAIAAACAAAAA
AAAAAC8AAAAAAAAABAAAAKIAAAD8/////////xcAAAAAAAAACwAAAAIAAACAAAAAAAAAABwAAAAA
AAAABAAAAIYAAAD8/////////wAAAAAAAAAAAQAAAIgAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAI0A
AAAAAAAAAAAAAAAAAAAAAAAAAQAAAAMAAABACgAAAAAAAAgAAAAAAAAAAQAAAAMAAADgCQAAAAAA
ABAAAAAAAAAAAQAAAAMAAAAgBgAAAAAAABgAAAAAAAAAAQAAAAMAAADgBgAAAAAAACAAAAAAAAAA
AQAAAAMAAACgBgAAAAAAACgAAAAAAAAAAQAAAAMAAACABwAAAAAAADAAAAAAAAAAAQAAAAMAAABA
BwAAAAAAADgAAAAAAAAAAQAAAAMAAADgBwAAAAAAAEAAAAAAAAAAAQAAAAMAAADgBAAAAAAAAEgA
AAAAAAAAAQAAAAMAAADABQAAAAAAAFAAAAAAAAAAAQAAAAMAAACABAAAAAAAAFgAAAAAAAAAAQAA
AAMAAABgCQAAAAAAAGAAAAAAAAAAAQAAAAMAAAAACQAAAAAAAGgAAAAAAAAAAQAAAAMAAADACAAA
AAAAAHAAAAAAAAAAAQAAAAMAAACACAAAAAAAAHgAAAAAAAAAAQAAAAMAAABACAAAAAAAAIAAAAAA
AAAAAQAAAAMAAABgBQAAAAAAAIgAAAAAAAAAAQAAAAMAAAAgBQAAAAAAAAAAAAAAAAAAAgAAAAEA
AABjAAAAAAAAAAQAAAAAAAAAAgAAAAEAAABqAAAAAAAAAAgAAAAAAAAAAgAAAAEAAACtAAAAAAAA
AAwAAAAAAAAAAgAAAAEAAAC/AAAAAAAAABAAAAAAAAAAAgAAAAEAAABYAQAAAAAAABQAAAAAAAAA
AgAAAAEAAAAZAgAAAAAAABgAAAAAAAAAAgAAAAEAAABiAwAAAAAAABwAAAAAAAAAAgAAAAEAAAB8
BAAAAAAAACAAAAAAAAAAAgAAAAEAAAAOBQAAAAAAACQAAAAAAAAAAgAAAAEAAAB6BQAAAAAAACgA
AAAAAAAAAgAAAAEAAACrCQAAAAAAACwAAAAAAAAAAgAAAAEAAACmCgAAAAAAADAAAAAAAAAAAgAA
AAEAAADcCwAAAAAAADQAAAAAAAAAAgAAAAEAAABMDAAAAAAAADgAAAAAAAAAAgAAAAEAAACOEQAA
AAAAADwAAAAAAAAAAgAAAAEAAAAHFAAAAAAAAEAAAAAAAAAAAgAAAAEAAACMGwAAAAAAAAAAAAAA
AAAAAgAAAAEAAAAQAAAAAAAAAAQAAAAAAAAAAgAAAAEAAACEAAAAAAAAAAgAAAAAAAAAAgAAAAEA
AADkAAAAAAAAAAwAAAAAAAAAAgAAAAEAAAA0AQAAAAAAABAAAAAAAAAAAgAAAAEAAABdAQAAAAAA
ABQAAAAAAAAAAgAAAAEAAACAAQAAAAAAABgAAAAAAAAAAgAAAAEAAADSAQAAAAAAABwAAAAAAAAA
AgAAAAEAAADbAQAAAAAAACAAAAAAAAAAAgAAAAEAAAAEAgAAAAAAACQAAAAAAAAAAgAAAAEAAAC9
AgAAAAAAACgAAAAAAAAAAgAAAAEAAAAgAwAAAAAAACwAAAAAAAAAAgAAAAEAAABBAwAAAAAAADAA
AAAAAAAAAgAAAAEAAACAAwAAAAAAADQAAAAAAAAAAgAAAAEAAACoAwAAAAAAADgAAAAAAAAAAgAA
AAEAAABKBAAAAAAAADwAAAAAAAAAAgAAAAEAAABSBAAAAAAAAEAAAAAAAAAAAgAAAAEAAABXBAAA
AAAAAEQAAAAAAAAAAgAAAAEAAABmBAAAAAAAAEgAAAAAAAAAAgAAAAEAAACgBAAAAAAAAEwAAAAA
AAAAAgAAAAEAAADpBAAAAAAAAFAAAAAAAAAAAgAAAAEAAAATBQAAAAAAAFQAAAAAAAAAAgAAAAEA
AAA0BQAAAAAAAFgAAAAAAAAAAgAAAAEAAAC+BQAAAAAAAFwAAAAAAAAAAgAAAAEAAAAvBgAAAAAA
AGAAAAAAAAAAAgAAAAEAAABuBgAAAAAAAGQAAAAAAAAAAgAAAAEAAADaBgAAAAAAAGgAAAAAAAAA
AgAAAAEAAAAfBwAAAAAAAGwAAAAAAAAAAgAAAAEAAABbBwAAAAAAAHAAAAAAAAAAAgAAAAEAAACV
BwAAAAAAAHQAAAAAAAAAAgAAAAEAAADABwAAAAAAAHgAAAAAAAAAAgAAAAEAAADsBwAAAAAAAHwA
AAAAAAAAAgAAAAEAAAD/BwAAAAAAAIAAAAAAAAAAAgAAAAEAAAARCAAAAAAAAIQAAAAAAAAAAgAA
AAEAAAAoCAAAAAAAAIgAAAAAAAAAAgAAAAEAAAA6CAAAAAAAAIwAAAAAAAAAAgAAAAEAAACICAAA
AAAAAJAAAAAAAAAAAgAAAAEAAADCCAAAAAAAAJQAAAAAAAAAAgAAAAEAAADkCAAAAAAAAJgAAAAA
AAAAAgAAAAEAAAA1CQAAAAAAAJwAAAAAAAAAAgAAAAEAAABRCQAAAAAAAKAAAAAAAAAAAgAAAAEA
AABaCQAAAAAAAKQAAAAAAAAAAgAAAAEAAACWCQAAAAAAAKgAAAAAAAAAAgAAAAEAAADECQAAAAAA
AKwAAAAAAAAAAgAAAAEAAADyCQAAAAAAALAAAAAAAAAAAgAAAAEAAAAyCgAAAAAAALQAAAAAAAAA
AgAAAAEAAAB3CgAAAAAAALgAAAAAAAAAAgAAAAEAAAB/CgAAAAAAALwAAAAAAAAAAgAAAAEAAADE
CgAAAAAAAMAAAAAAAAAAAgAAAAEAAADvCgAAAAAAAMQAAAAAAAAAAgAAAAEAAAA/CwAAAAAAAMgA
AAAAAAAAAgAAAAEAAACGCwAAAAAAAMwAAAAAAAAAAgAAAAEAAACOCwAAAAAAANAAAAAAAAAAAgAA
AAEAAACXCwAAAAAAANQAAAAAAAAAAgAAAAEAAACoCwAAAAAAANgAAAAAAAAAAgAAAAEAAACxCwAA
AAAAANwAAAAAAAAAAgAAAAEAAAAEDAAAAAAAAOAAAAAAAAAAAgAAAAEAAAAoDAAAAAAAAOQAAAAA
AAAAAgAAAAEAAACPDAAAAAAAAOgAAAAAAAAAAgAAAAEAAADEDAAAAAAAAOwAAAAAAAAAAgAAAAEA
AAA0DQAAAAAAAPAAAAAAAAAAAgAAAAEAAABGDQAAAAAAAPQAAAAAAAAAAgAAAAEAAABxDQAAAAAA
APgAAAAAAAAAAgAAAAEAAACJDQAAAAAAAPwAAAAAAAAAAgAAAAEAAAC5DQAAAAAAAAABAAAAAAAA
AgAAAAEAAADjDQAAAAAAAAQBAAAAAAAAAgAAAAEAAADrDQAAAAAAAAgBAAAAAAAAAgAAAAEAAAAJ
DgAAAAAAAAwBAAAAAAAAAgAAAAEAAAAkDgAAAAAAABABAAAAAAAAAgAAAAEAAAB8DgAAAAAAABQB
AAAAAAAAAgAAAAEAAAC9DgAAAAAAABgBAAAAAAAAAgAAAAEAAAAODwAAAAAAABwBAAAAAAAAAgAA
AAEAAAA9DwAAAAAAACABAAAAAAAAAgAAAAEAAACODwAAAAAAACQBAAAAAAAAAgAAAAEAAADCDwAA
AAAAACgBAAAAAAAAAgAAAAEAAADwDwAAAAAAACwBAAAAAAAAAgAAAAEAAAAgEAAAAAAAADABAAAA
AAAAAgAAAAEAAABxEAAAAAAAADQBAAAAAAAAAgAAAAEAAAB5EAAAAAAAADgBAAAAAAAAAgAAAAEA
AACCEAAAAAAAADwBAAAAAAAAAgAAAAEAAACLEAAAAAAAAEABAAAAAAAAAgAAAAEAAADEEAAAAAAA
AEQBAAAAAAAAAgAAAAEAAAAPEQAAAAAAAEgBAAAAAAAAAgAAAAEAAAAXEQAAAAAAAEwBAAAAAAAA
AgAAAAEAAAAgEQAAAAAAAFABAAAAAAAAAgAAAAEAAAAxEQAAAAAAAFQBAAAAAAAAAgAAAAEAAAA6
EQAAAAAAAFgBAAAAAAAAAgAAAAEAAACfEQAAAAAAAFwBAAAAAAAAAgAAAAEAAADkEQAAAAAAAGAB
AAAAAAAAAgAAAAEAAAD9EQAAAAAAAGQBAAAAAAAAAgAAAAEAAAAcEgAAAAAAAGgBAAAAAAAAAgAA
AAEAAABDEgAAAAAAAGwBAAAAAAAAAgAAAAEAAAB9EgAAAAAAAHABAAAAAAAAAgAAAAEAAACcEgAA
AAAAAHQBAAAAAAAAAgAAAAEAAADAEgAAAAAAAHgBAAAAAAAAAgAAAAEAAADoEgAAAAAAAHwBAAAA
AAAAAgAAAAEAAAAIFQAAAAAAAIABAAAAAAAAAgAAAAEAAACCFQAAAAAAAIQBAAAAAAAAAgAAAAEA
AABNFwAAAAAAAIgBAAAAAAAAAgAAAAEAAABzFwAAAAAAAIwBAAAAAAAAAgAAAAEAAACwFwAAAAAA
AJABAAAAAAAAAgAAAAEAAADIFwAAAAAAAJQBAAAAAAAAAgAAAAEAAADhFwAAAAAAAJgBAAAAAAAA
AgAAAAEAAAD1FwAAAAAAAJwBAAAAAAAAAgAAAAEAAAA3GAAAAAAAAKABAAAAAAAAAgAAAAEAAABb
GAAAAAAAAKQBAAAAAAAAAgAAAAEAAACEGAAAAAAAAKgBAAAAAAAAAgAAAAEAAAANGQAAAAAAAKwB
AAAAAAAAAgAAAAEAAADmGQAAAAAAALABAAAAAAAAAgAAAAEAAAAVGgAAAAAAALQBAAAAAAAAAgAA
AAEAAAB3GgAAAAAAALgBAAAAAAAAAgAAAAEAAACTGgAAAAAAALwBAAAAAAAAAgAAAAEAAACcGgAA
AAAAAMABAAAAAAAAAgAAAAEAAABTGwAAAAAAAMQBAAAAAAAAAgAAAAEAAACtGwAAAAAAAMgBAAAA
AAAAAgAAAAEAAADRGwAAAAAAAMwBAAAAAAAAAgAAAAEAAABXHAAAAAAAANABAAAAAAAAAgAAAAEA
AACBHAAAAAAAANQBAAAAAAAAAgAAAAEAAADCHAAAAAAAANgBAAAAAAAAAgAAAAEAAADjHAAAAAAA
ANwBAAAAAAAAAgAAAAEAAAAtHQAAAAAAAOABAAAAAAAAAgAAAAEAAAAyHQAAAAAAAOQBAAAAAAAA
AgAAAAEAAACAHQAAAAAAAOgBAAAAAAAAAgAAAAEAAAC3HQAAAAAAAOwBAAAAAAAAAgAAAAEAAADq
HQAAAAAAAPABAAAAAAAAAgAAAAEAAAA3HgAAAAAAAPQBAAAAAAAAAgAAAAEAAACmHgAAAAAAAPgB
AAAAAAAAAgAAAAEAAADTHgAAAAAAAPwBAAAAAAAAAgAAAAEAAAD0HgAAAAAAAAACAAAAAAAAAgAA
AAEAAAANHwAAAAAAAAQCAAAAAAAAAgAAAAEAAAAWHwAAAAAAAAgCAAAAAAAAAgAAAAEAAADcHwAA
AAAAAAwCAAAAAAAAAgAAAAEAAABVIAAAAAAAABACAAAAAAAAAgAAAAEAAACVIAAAAAAAABQCAAAA
AAAAAgAAAAEAAACoIAAAAAAAABgCAAAAAAAAAgAAAAEAAACtIAAAAAAAABwCAAAAAAAAAgAAAAEA
AAC9IAAAAAAAACACAAAAAAAAAgAAAAEAAADNIAAAAAAAACQCAAAAAAAAAgAAAAEAAADcIAAAAAAA
ACgCAAAAAAAAAgAAAAQAAAAUAAAAAAAAACwCAAAAAAAAAgAAAAEAAAAIIQAAAAAAADACAAAAAAAA
AgAAAAEAAAA8IQAAAAAAADQCAAAAAAAAAgAAAAEAAABVIQAAAAAAADgCAAAAAAAAAgAAAAEAAACB
IQAAAAAAADwCAAAAAAAAAgAAAAEAAACbIQAAAAAAAEACAAAAAAAAAgAAAAEAAACwIQAAAAAAAEQC
AAAAAAAAAgAAAAEAAADZIQAAAAAAAEgCAAAAAAAAAgAAAAEAAADuIQAAAAAAAEwCAAAAAAAAAgAA
AAEAAAAJIgAAAAAAAFACAAAAAAAAAgAAAAEAAAAgIgAAAAAAAFQCAAAAAAAAAgAAAAEAAAA9IgAA
AAAAAFgCAAAAAAAAAgAAAAEAAABbIgAAAAAAAFwCAAAAAAAAAgAAAAEAAAB5IgAAAAAAAGACAAAA
AAAAAgAAAAEAAACNIgAAAAAAAGQCAAAAAAAAAgAAAAEAAACxIgAAAAAAAGgCAAAAAAAAAgAAAAEA
AADcIgAAAAAAAGwCAAAAAAAAAgAAAAEAAABdIwAAAAAAAHACAAAAAAAAAgAAAAEAAABvIwAAAAAA
AAAAAAAAAAAAAgAAAAEAAAAAAAAAAAAAAAQAAAAAAAAAAgAAAAEAAABvAAAAAAAAAAgAAAAAAAAA
AgAAAAEAAABwAAAAAAAAAAwAAAAAAAAAAgAAAAEAAADEAAAAAAAAABAAAAAAAAAAAgAAAAEAAADQ
AAAAAAAAABQAAAAAAAAAAgAAAAEAAADqAAAAAAAAABgAAAAAAAAAAgAAAAEAAAD3AAAAAAAAABwA
AAAAAAAAAgAAAAEAAAA0AQAAAAAAACAAAAAAAAAAAgAAAAEAAAA6AQAAAAAAACQAAAAAAAAAAgAA
AAEAAABXAQAAAAAAACgAAAAAAAAAAgAAAAEAAABYAQAAAAAAACwAAAAAAAAAAgAAAAEAAABdAQAA
AAAAADAAAAAAAAAAAgAAAAEAAABiAQAAAAAAADQAAAAAAAAAAgAAAAEAAABwAQAAAAAAADgAAAAA
AAAAAgAAAAEAAACJAQAAAAAAADwAAAAAAAAAAgAAAAEAAACQAQAAAAAAAEAAAAAAAAAAAgAAAAEA
AADkAQAAAAAAAEQAAAAAAAAAAgAAAAEAAADrAQAAAAAAAEgAAAAAAAAAAgAAAAEAAAAiAgAAAAAA
AEwAAAAAAAAAAgAAAAEAAAB6AgAAAAAAAFAAAAAAAAAAAgAAAAEAAACBAgAAAAAAAFQAAAAAAAAA
AgAAAAEAAAAJAwAAAAAAAFgAAAAAAAAAAgAAAAEAAAAQAwAAAAAAAFwAAAAAAAAAAgAAAAEAAAA7
AwAAAAAAAGAAAAAAAAAAAgAAAAEAAABdAwAAAAAAAGQAAAAAAAAAAgAAAAEAAABnAwAAAAAAAGgA
AAAAAAAAAgAAAAEAAABwAwAAAAAAAGwAAAAAAAAAAgAAAAEAAACHAwAAAAAAAHAAAAAAAAAAAgAA
AAEAAACMAwAAAAAAAHQAAAAAAAAAAgAAAAEAAACRAwAAAAAAAHgAAAAAAAAAAgAAAAEAAACWAwAA
AAAAAHwAAAAAAAAAAgAAAAEAAACaAwAAAAAAAIAAAAAAAAAAAgAAAAEAAACiAwAAAAAAAIQAAAAA
AAAAAgAAAAEAAAAKBAAAAAAAAIgAAAAAAAAAAgAAAAEAAAAOBAAAAAAAAIwAAAAAAAAAAgAAAAEA
AAAQBAAAAAAAAJAAAAAAAAAAAgAAAAEAAAASBAAAAAAAAJQAAAAAAAAAAgAAAAEAAAAUBAAAAAAA
AJgAAAAAAAAAAgAAAAEAAAAWBAAAAAAAAJwAAAAAAAAAAgAAAAEAAAAbBAAAAAAAAKAAAAAAAAAA
AgAAAAEAAABzBAAAAAAAAKQAAAAAAAAAAgAAAAEAAAB0BAAAAAAAAKgAAAAAAAAAAgAAAAEAAAB2
BAAAAAAAAKwAAAAAAAAAAgAAAAEAAAB4BAAAAAAAALAAAAAAAAAAAgAAAAEAAAB6BAAAAAAAALQA
AAAAAAAAAgAAAAEAAAB8BAAAAAAAALgAAAAAAAAAAgAAAAEAAACBBAAAAAAAALwAAAAAAAAAAgAA
AAEAAACQBAAAAAAAAMAAAAAAAAAAAgAAAAEAAACmBAAAAAAAAMQAAAAAAAAAAgAAAAEAAACxBAAA
AAAAAMgAAAAAAAAAAgAAAAEAAAC7BAAAAAAAAMwAAAAAAAAAAgAAAAEAAADpBAAAAAAAANAAAAAA
AAAAAgAAAAEAAADvBAAAAAAAANQAAAAAAAAAAgAAAAEAAAAMBQAAAAAAANgAAAAAAAAAAgAAAAEA
AAANBQAAAAAAANwAAAAAAAAAAgAAAAEAAAAOBQAAAAAAAOAAAAAAAAAAAgAAAAEAAAATBQAAAAAA
AOQAAAAAAAAAAgAAAAEAAAAYBQAAAAAAAOgAAAAAAAAAAgAAAAEAAAAgBQAAAAAAAOwAAAAAAAAA
AgAAAAEAAAA9BQAAAAAAAPAAAAAAAAAAAgAAAAEAAAB6BQAAAAAAAPQAAAAAAAAAAgAAAAEAAAB/
BQAAAAAAAPgAAAAAAAAAAgAAAAEAAACIBgAAAAAAAPwAAAAAAAAAAgAAAAEAAAAVBwAAAAAAAAAB
AAAAAAAAAgAAAAEAAAAnBwAAAAAAAAQBAAAAAAAAAgAAAAEAAAB1BwAAAAAAAAgBAAAAAAAAAgAA
AAEAAACEBwAAAAAAAAwBAAAAAAAAAgAAAAEAAACqBwAAAAAAABABAAAAAAAAAgAAAAEAAADaBwAA
AAAAABQBAAAAAAAAAgAAAAEAAAD2BwAAAAAAABgBAAAAAAAAAgAAAAEAAABICAAAAAAAABwBAAAA
AAAAAgAAAAEAAABSCAAAAAAAACABAAAAAAAAAgAAAAEAAABhCAAAAAAAACQBAAAAAAAAAgAAAAEA
AABrCAAAAAAAACgBAAAAAAAAAgAAAAEAAAB6CAAAAAAAACwBAAAAAAAAAgAAAAEAAACfCAAAAAAA
ADABAAAAAAAAAgAAAAEAAAC4CAAAAAAAADQBAAAAAAAAAgAAAAEAAADHCAAAAAAAADgBAAAAAAAA
AgAAAAEAAADQCAAAAAAAADwBAAAAAAAAAgAAAAEAAADtCAAAAAAAAEABAAAAAAAAAgAAAAEAAAAU
CQAAAAAAAEQBAAAAAAAAAgAAAAEAAABxCQAAAAAAAEgBAAAAAAAAAgAAAAEAAACrCQAAAAAAAEwB
AAAAAAAAAgAAAAEAAADNCQAAAAAAAFABAAAAAAAAAgAAAAEAAAARCgAAAAAAAFQBAAAAAAAAAgAA
AAEAAACWCgAAAAAAAFgBAAAAAAAAAgAAAAEAAACmCgAAAAAAAFwBAAAAAAAAAgAAAAEAAACrCgAA
AAAAAGABAAAAAAAAAgAAAAEAAACwCgAAAAAAAGQBAAAAAAAAAgAAAAEAAADNCgAAAAAAAGgBAAAA
AAAAAgAAAAEAAAANCwAAAAAAAGwBAAAAAAAAAgAAAAEAAADFCwAAAAAAAHABAAAAAAAAAgAAAAEA
AADcCwAAAAAAAHQBAAAAAAAAAgAAAAEAAADhCwAAAAAAAHgBAAAAAAAAAgAAAAEAAADwCwAAAAAA
AHwBAAAAAAAAAgAAAAEAAAAKDAAAAAAAAIABAAAAAAAAAgAAAAEAAAANDAAAAAAAAIQBAAAAAAAA
AgAAAAEAAAARDAAAAAAAAIgBAAAAAAAAAgAAAAEAAABKDAAAAAAAAIwBAAAAAAAAAgAAAAEAAABL
DAAAAAAAAJABAAAAAAAAAgAAAAEAAABMDAAAAAAAAJQBAAAAAAAAAgAAAAEAAABRDAAAAAAAAJgB
AAAAAAAAAgAAAAEAAAChDAAAAAAAAJwBAAAAAAAAAgAAAAEAAACwDAAAAAAAAKABAAAAAAAAAgAA
AAEAAADNDAAAAAAAAKQBAAAAAAAAAgAAAAEAAADrDAAAAAAAAKgBAAAAAAAAAgAAAAEAAAATDgAA
AAAAAKwBAAAAAAAAAgAAAAEAAAArDgAAAAAAALABAAAAAAAAAgAAAAEAAAC1DgAAAAAAALQBAAAA
AAAAAgAAAAEAAADEDgAAAAAAALgBAAAAAAAAAgAAAAEAAAB7EQAAAAAAALwBAAAAAAAAAgAAAAEA
AACOEQAAAAAAAMABAAAAAAAAAgAAAAEAAACTEQAAAAAAAMQBAAAAAAAAAgAAAAEAAACmEgAAAAAA
AMgBAAAAAAAAAgAAAAEAAACwEgAAAAAAAMwBAAAAAAAAAgAAAAEAAADJEgAAAAAAANABAAAAAAAA
AgAAAAEAAADWEgAAAAAAANQBAAAAAAAAAgAAAAEAAADAEwAAAAAAANgBAAAAAAAAAgAAAAEAAADg
EwAAAAAAANwBAAAAAAAAAgAAAAEAAADlEwAAAAAAAOABAAAAAAAAAgAAAAEAAAD5EwAAAAAAAOQB
AAAAAAAAAgAAAAEAAAAHFAAAAAAAAOgBAAAAAAAAAgAAAAEAAAAMFAAAAAAAAOwBAAAAAAAAAgAA
AAEAAABhFAAAAAAAAPABAAAAAAAAAgAAAAEAAAB+FAAAAAAAAPQBAAAAAAAAAgAAAAEAAACFFAAA
AAAAAPgBAAAAAAAAAgAAAAEAAACsFQAAAAAAAPwBAAAAAAAAAgAAAAEAAAC6FQAAAAAAAAACAAAA
AAAAAgAAAAEAAAC/FQAAAAAAAAQCAAAAAAAAAgAAAAEAAABjFgAAAAAAAAgCAAAAAAAAAgAAAAEA
AABxFgAAAAAAAAwCAAAAAAAAAgAAAAEAAAB2FgAAAAAAABACAAAAAAAAAgAAAAEAAADBFgAAAAAA
ABQCAAAAAAAAAgAAAAEAAADhFgAAAAAAABgCAAAAAAAAAgAAAAEAAADmFgAAAAAAABwCAAAAAAAA
AgAAAAEAAAAJFwAAAAAAACACAAAAAAAAAgAAAAEAAAAXFwAAAAAAACQCAAAAAAAAAgAAAAEAAAAc
FwAAAAAAACgCAAAAAAAAAgAAAAEAAABuGAAAAAAAACwCAAAAAAAAAgAAAAEAAABwGAAAAAAAADAC
AAAAAAAAAgAAAAEAAACSGAAAAAAAADQCAAAAAAAAAgAAAAEAAACdGAAAAAAAADgCAAAAAAAAAgAA
AAEAAACqGAAAAAAAADwCAAAAAAAAAgAAAAEAAAB/GwAAAAAAAEACAAAAAAAAAgAAAAEAAACIGwAA
AAAAAEQCAAAAAAAAAgAAAAEAAACMGwAAAAAAAEgCAAAAAAAAAgAAAAEAAACRGwAAAAAAAEwCAAAA
AAAAAgAAAAEAAADYHgAAAAAAAFACAAAAAAAAAgAAAAEAAADgHgAAAAAAAFQCAAAAAAAAAgAAAAEA
AAD6HgAAAAAAAFgCAAAAAAAAAgAAAAEAAAD7HgAAAAAAAFwCAAAAAAAAAgAAAAEAAAACHwAAAAAA
AGACAAAAAAAAAgAAAAEAAADpIAAAAAAAAGQCAAAAAAAAAgAAAAEAAADqIAAAAAAAAGgCAAAAAAAA
AgAAAAEAAADrIAAAAAAAAGwCAAAAAAAAAgAAAAEAAAD3IAAAAAAAAHACAAAAAAAAAgAAAAQAAAAA
AAAAAAAAAHQCAAAAAAAAAgAAAAQAAAAzAAAAAAAAAHgCAAAAAAAAAgAAAAEAAAD3IAAAAAAAAHwC
AAAAAAAAAgAAAAEAAAAWIQAAAAAAAIACAAAAAAAAAgAAAAEAAABKIQAAAAAAAIQCAAAAAAAAAgAA
AAEAAABkIQAAAAAAAIgCAAAAAAAAAgAAAAEAAACLIQAAAAAAAIwCAAAAAAAAAgAAAAEAAAC/IQAA
AAAAAJACAAAAAAAAAgAAAAEAAADjIQAAAAAAAJQCAAAAAAAAAgAAAAEAAAD4IQAAAAAAAJgCAAAA
AAAAAgAAAAEAAACXIgAAAAAAAJwCAAAAAAAAAgAAAAEAAAAFIwAAAAAAAKACAAAAAAAAAgAAAAEA
AAATIwAAAAAAAKQCAAAAAAAAAgAAAAEAAAAYIwAAAAAAAKgCAAAAAAAAAgAAAAEAAABQIwAAAAAA
AKwCAAAAAAAAAgAAAAEAAAB0IwAAAAAAALACAAAAAAAAAgAAAAUAAAAAAAAAAAAAALQCAAAAAAAA
AgAAAAUAAAAgAAAAAAAAAEgBAAAAAAAAAQAAAI0AAAAAAAAAAAAAAAAFAAAAAAAAAQAAAIgAAAAA
AAAAAAAAAAAuc3ltdGFiAC5zdHJ0YWIALnNoc3RydGFiAC5yZWxhX19wYXRjaGFibGVfZnVuY3Rp
b25fZW50cmllcwAucmVsYS50ZXh0AC5ic3MALnJlbGEuZGF0YQAucmVsYS5yb2RhdGEALnJlbGFf
X21jb3VudF9sb2MALnJlbGEuaW5pdC50ZXh0AC5yZWxhLmV4aXQudGV4dAAubW9kaW5mbwAucmVs
YS5leGl0LmRhdGEALnJlbGEuaW5pdC5kYXRhAC5yZWxhLnByaW50a19pbmRleAAuY29tbWVudAAu
bm90ZS5HTlUtc3RhY2sALm5vdGUuZ251LnByb3BlcnR5AC5yZWxhLnJldHVybl9zaXRlcwAucmVs
YS5jYWxsX3NpdGVzAC5vcmNfdW53aW5kAC5yZWxhLm9yY191bndpbmRfaXAALm5vdGUuZ251LmJ1
aWxkLWlkAC5yZWxhLmdudS5saW5rb25jZS50aGlzX21vZHVsZQAubm90ZS5MaW51eAAub3JjX2hl
YWRlcgAuQlRGAC5CVEYuYmFzZQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAABAAAAgwAAAAAAAAAAAAAAAAAAAEAA
AAAAAAAAmAAAAAAAAAADAAAAAAAAAAgAAAAAAAAAAAAAAAAAAAAbAAAABAAAAEAAAAAAAAAAAAAA
AAAAAAAYjgAAAAAAAMgBAAAAAAAAKAAAAAEAAAAIAAAAAAAAABgAAAAAAAAAQgAAAAEAAAAGAAAA
AAAAAAAAAAAAAAAA2AAAAAAAAAB0IwAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAD0AAAAE
AAAAQAAAAAAAAAAAAAAAAAAAAOCPAAAAAAAAwBgAAAAAAAAoAAAAAwAAAAgAAAAAAAAAGAAAAAAA
AABIAAAACAAAAAMAAAAAAAAAAAAAAAAAAABMJAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAA
AAAAAAAAAAAAUgAAAAEAAAADAAAAAAAAAAAAAAAAAAAAUCQAAAAAAABQAQAAAAAAAAAAAAAAAAAA
IAAAAAAAAAAAAAAAAAAAAE0AAAAEAAAAQAAAAAAAAAAAAAAAAAAAAKCoAAAAAAAAeAAAAAAAAAAo
AAAABgAAAAgAAAAAAAAAGAAAAAAAAABdAAAAAQAAAAIAAAAAAAAAAAAAAAAAAACgJQAAAAAAAGgP
AAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAAAAAAAWAAAAAQAAABAAAAAAAAAAAAAAAAAAAAAGKkA
AAAAAACQEgAAAAAAACgAAAAIAAAACAAAAAAAAAAYAAAAAAAAAGoAAAABAAAAAgAAAAAAAAAAAAAA
AAAAAAg1AAAAAAAAkAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAABlAAAABAAAAEAAAAAA
AAAAAAAAAAAAAACouwAAAAAAALABAAAAAAAAKAAAAAoAAAAIAAAAAAAAABgAAAAAAAAAfAAAAAEA
AAAGAAAAAAAAAAAAAAAAAAAAmDUAAAAAAAAzAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAA
AHcAAAAEAAAAQAAAAAAAAAAAAAAAAAAAAFi9AAAAAAAAeAAAAAAAAAAoAAAADAAAAAgAAAAAAAAA
GAAAAAAAAACMAAAAAQAAAAYAAAAAAAAAAAAAAAAAAADQNQAAAAAAACAAAAAAAAAAAAAAAAAAAAAQ
AAAAAAAAAAAAAAAAAAAAhwAAAAQAAABAAAAAAAAAAAAAAAAAAAAA0L0AAAAAAAAwAAAAAAAAACgA
AAAOAAAACAAAAAAAAAAYAAAAAAAAAJcAAAABAAAAAgAAAAAAAAAAAAAAAAAAAPA1AAAAAAAARAEA
AAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAClAAAAAQAAAAMAAAAAAAAAAAAAAAAAAAA4NwAA
AAAAAAgAAAAAAAAAAAAAAAAAAAAIAAAAAAAAAAAAAAAAAAAAoAAAAAQAAABAAAAAAAAAAAAAAAAA
AAAAAL4AAAAAAAAYAAAAAAAAACgAAAARAAAACAAAAAAAAAAYAAAAAAAAALUAAAABAAAAAwAAAAAA
AAAAAAAAAAAAAEA3AAAAAAAACAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAAAAAACwAAAABAAA
AEAAAAAAAAAAAAAAAAAAAAAYvgAAAAAAABgAAAAAAAAAKAAAABMAAAAIAAAAAAAAABgAAAAAAAAA
xQAAAAEAAAADAAAAAAAAAAAAAAAAAAAASDcAAAAAAACQAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAA
AAAAAAAAAMAAAAAEAAAAQAAAAAAAAAAAAAAAAAAAADC+AAAAAAAAsAEAAAAAAAAoAAAAFQAAAAgA
AAAAAAAAGAAAAAAAAADTAAAAAQAAADAAAAAAAAAAAAAAAAAAAADYNwAAAAAAAFQAAAAAAAAAAAAA
AAAAAAABAAAAAAAAAAEAAAAAAAAA3AAAAAEAAAAAAAAAAAAAAAAAAAAAAAAALDgAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAOwAAAAHAAAAAgAAAAAAAAAAAAAAAAAAADA4AAAA
AAAAIAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAAAAAAAEAQAAAQAAAAIAAAAAAAAAAAAAAAAA
AABQOAAAAAAAAEQAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAQAAAAAAAAA/wAAAAQAAABAAAAAAAAA
AAAAAAAAAAAA4L8AAAAAAACYAQAAAAAAACgAAAAaAAAACAAAAAAAAAAYAAAAAAAAABcBAAABAAAA
AgAAAAAAAAAAAAAAAAAAAJQ4AAAAAAAAdAIAAAAAAAAAAAAAAAAAAAEAAAAAAAAABAAAAAAAAAAS
AQAABAAAAEAAAAAAAAAAAAAAAAAAAAB4wQAAAAAAALgOAAAAAAAAKAAAABwAAAAIAAAAAAAAABgA
AAAAAAAAIwEAAAEAAAACAAAAAAAAAAAAAAAAAAAACDsAAAAAAAAUBAAAAAAAAAAAAAAAAAAAAQAA
AAAAAAAGAAAAAAAAADQBAAABAAAAAgAAAAAAAAAAAAAAAAAAABw/AAAAAAAAuAIAAAAAAAAAAAAA
AAAAAAEAAAAAAAAABAAAAAAAAAAvAQAABAAAAEAAAAAAAAAAAAAAAAAAAAAw0AAAAAAAAFAQAAAA
AAAAKAAAAB8AAAAIAAAAAAAAABgAAAAAAAAAQwEAAAcAAAACAAAAAAAAAAAAAAAAAAAA1EEAAAAA
AAAkAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAFsBAAABAAAAAwAAAAAAAAAAAAAAAAAA
APhBAAAAAAAAQAUAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABWAQAABAAAAEAAAAAAAAAA
AAAAAAAAAACA4AAAAAAAADAAAAAAAAAAKAAAACIAAAAIAAAAAAAAABgAAAAAAAAAdQEAAAcAAAAC
AAAAAAAAAAAAAAAAAAAAOEcAAAAAAAAwAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAIEB
AAABAAAAAgAAAAAAAAAAAAAAAAAAAGhHAAAAAAAAFAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAA
AAAAAACNAQAAAQAAAAAAAAAAAAAAAAAAAAAAAAB8RwAAAAAAAIEoAAAAAAAAAAAAAAAAAAABAAAA
AAAAAAAAAAAAAAAAkgEAAAEAAAAAAAAAAAAAAAAAAAAAAAAA/W8AAAAAAADeAgAAAAAAAAAAAAAA
AAAAAQAAAAAAAAAAAAAAAAAAAAEAAAACAAAAAAAAAAAAAAAAAAAAAAAAAOByAAAAAAAAyBAAAAAA
AAApAAAAgQAAAAgAAAAAAAAAGAAAAAAAAAAJAAAAAwAAAAAAAAAAAAAAAAAAAAAAAACogwAAAAAA
AGsKAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAEQAAAAMAAAAAAAAAAAAAAAAAAAAAAAAA
sOAAAAAAAACcAQAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAA==
PAYLOAD
    checkhash "$1/cros-ec-cec.ko" c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af || die "Invalid payload cros-ec-cec.ko." "内嵌文件 cros-ec-cec.ko 校验失败。"
}
main "$@"
