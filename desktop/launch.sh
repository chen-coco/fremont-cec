#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Run as the desktop user. Only the offline installer is invoked through sudo.
set -euo pipefail
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
unset CDPATH BASH_ENV ENV
loc=${LC_ALL:-${LC_MESSAGES:-${LANGUAGE:-${LANG:-C}}}}
case ${loc,,} in zh|zh_*|zh-*|zh.*|zh:*) ui=zh-CN;; *) ui=en;; esac
show() {
    if [[ $ui == zh-CN ]]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
finish() {
    local rc=$?
    trap - EXIT
    if (( rc != 0 )); then
        show "Action failed. Read the messages above before retrying." "操作失败，请先查看上面的提示。"
    fi
    if [[ -t 0 ]]; then
        show "Press Enter to close." "按回车键关闭窗口。"
        read -r _ || true
    fi
    exit "$rc"
}
trap finish EXIT
[[ $# == 1 ]] || exit 2
action=$1
case "$action" in
    install) show "Try pa3, CEC 1.4 and audio recovery for one boot. Reboot without confirming to restore stock software." \
        "试用一次 pa3、CEC 1.4 和音量恢复服务。试用后不确认，再重启将恢复原厂软件。";;
    status) show "Checking driver, CEC services and boot status." "检查驱动、CEC 服务及开机状态。";;
    confirm) show "Keep the tested patch enabled after reboots." "确认保留已试用的补丁，今后开机继续启用。";;
    rollback) show "Disable the patch. Reboot afterwards. Files will be kept." "停用补丁并保留文件，完成后请重启。";;
    uninstall) show "Remove this package. Reboot afterwards." "卸载本包，完成后请重启。";;
    *) exit 2;;
esac
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
target=$PWD/install.sh
if [[ ! -f $target || -L $target || ! -f SHA256SUMS ]]; then
    show "Extract the complete ZIP first. Keep all files together." "请先完整解压 ZIP 并保留目录结构。"
    exit 1
fi
expected=
while read -r hash path; do
    if [[ $path == install.sh ]]; then expected=$hash; break; fi
done < SHA256SUMS
actual=$(sha256sum < "$target")
if [[ -z $expected || ${actual%% *} != "$expected" ]]; then
    show "Installer checksum mismatch. Download a fresh copy." "安装器校验失败，请重新下载。"
    exit 1
fi
show "Enter the SteamOS account password if sudo asks for it." "若 sudo 提示输入密码，请使用 SteamOS 账户密码。"
/usr/bin/sudo -- /usr/bin/bash "$target" --lang "$ui" "$action"
