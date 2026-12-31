#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Assemble the offline installer with the checked v1.1.0 binary. No compilation."""
from pathlib import Path
import base64
import hashlib
import sys

root = Path(__file__).resolve().parents[1]
expected = "c9d69143260275dda7e27605d749844596020da20dd1dfbf6dfa98df1bc5b8af"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def build():
    src = (root / 'installer/manage.sh').read_bytes()
    unit = (root / 'installer/fremont-cec.service').read_bytes()
    ko = (root / 'cros-ec-cec.ko').read_bytes()
    if digest(ko) != expected:
        raise SystemExit("Unexpected driver binary / 模块校验失败")
    if src.count(b'__KO_HASH__') != 1 or b'\r' in src + unit:
        raise SystemExit("Invalid template or line endings / 模板或换行符异常")
    src = src.replace(b'__KO_HASH__', expected.encode())
    ctrl = src + b'\nmain "$@"\n'
    script = src + b'\nunpack_payload() {\n'
    for name, data in [('manage', ctrl), ('service', unit), ('cros-ec-cec.ko', ko)]:
        script += f"""    base64 -d > "$1/{name}" <<'PAYLOAD'
""".encode()
        script += base64.encodebytes(data)
        script += f"""PAYLOAD
    checkhash "$1/{name}" {digest(data)} || die "Invalid payload {name}." "内嵌文件 {name} 校验失败。"
""".encode()
    return script + b'}\nmain "$@"\n'


if __name__ == '__main__':
    dest = root / 'install.sh'
    contents = build()
    if sys.argv[1:] == ['--check']:
        if dest.read_bytes() != contents:
            raise SystemExit("Installer differs from sources / 安装器和源码不一致")
    elif sys.argv[1:]:
        raise SystemExit("python3 installer/build.py [--check]")
    else:
        dest.write_bytes(contents)
        dest.chmod(0o755)
    print(digest(contents), dest.name)
