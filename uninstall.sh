#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Works from the extracted bundle or with the installed manager.
set -euo pipefail
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
unset CDPATH BASH_ENV ENV
here=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
if [[ -f $here/install.sh ]]; then
    exec /usr/bin/bash "$here/install.sh" uninstall "$@"
fi
if (( EUID != 0 )); then
    printf '%s\n' "Run / 请执行   sudo bash $0" >&2
    exit 1
fi
if [[ -f /var/lib/fremont-cec/manage ]]; then
    exec /usr/bin/bash /var/lib/fremont-cec/manage uninstall "$@"
fi
printf '%s\n' 'Manager unavailable. Run the installer with uninstall from the complete bundle.' \
    '未找到管理器。请在完整安装包内运行 sudo bash ./install.sh uninstall。' >&2
exit 1
