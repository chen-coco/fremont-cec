#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Assemble the v1.2.0 offline installer from the two verified payloads."""
from pathlib import Path
import base64
import hashlib
import lzma
import sys

root = Path(__file__).resolve().parents[1]
expected = "07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6"
cecd_hash = "98f295ee6090a35c0d22741c2074554d8e2da07dc67cdd1d1c3b37584e7bf097"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def build():
    src = (root / 'installer/manage.sh').read_bytes()
    unit = (root / 'installer/fremont-cec.service').read_bytes()
    ko = (root / 'cros-ec-cec.ko').read_bytes()
    packed = (root / 'userspace/cecd.xz').read_bytes()
    cecd = lzma.decompress(packed)
    if digest(ko) != expected:
        raise SystemExit("Unexpected driver binary / 模块校验失败")
    if digest(cecd) != cecd_hash:
        raise SystemExit("Unexpected cecd binary / cecd 校验失败")
    if (src.count(b'__KO_HASH__') != 1 or src.count(b'__CECD_HASH__') != 1
            or b'\r' in src + unit):
        raise SystemExit("Invalid template or line endings / 模板或换行符异常")
    src = src.replace(b'__KO_HASH__', expected.encode())
    src = src.replace(b'__CECD_HASH__', cecd_hash.encode())
    ctrl = src + b'\nmain "$@"\n'
    script = src + b'\nunpack_payload() {\n'
    for name, data in [('manage', ctrl), ('service', unit), ('cros-ec-cec.ko', ko),
                       ('cecd', cecd)]:
        decompress = " | xz -dc" if name == 'cecd' else ""
        script += f"""    base64 -d <<'PAYLOAD'{decompress} > "$1/{name}"
""".encode()
        script += base64.encodebytes(packed if name == 'cecd' else data)
        script += f"""PAYLOAD
    checkhash "$1/{name}" {digest(data)} || die "Invalid payload {name}." "内嵌文件 {name} 校验失败。"
""".encode()
    # Include the license texts even in a single-file download.
    notices = b'\n'.join((root / name).read_bytes() for name in
                         ('COPYING', 'userspace/COPYING.LESSER', 'userspace/THIRD-PARTY.txt'))
    script += b"}\nshow_licenses() {\n    base64 -d <<'NOTICES' | xz -dc\n"
    script += base64.encodebytes(lzma.compress(notices))
    return script + b'NOTICES\n}\nmain "$@"\n'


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
