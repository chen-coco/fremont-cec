#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Assemble the v1.3.0 offline installer from the tested Fremont payloads."""
from pathlib import Path
import base64
import hashlib
import lzma
import sys

root = Path(__file__).resolve().parents[1]
expected = "07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6"
programs = {
    "cecd": ("__CECD_HASH__", "a32125514f3ca664f67456f91c1b7847d31ae7519ea2fe87646e8469fa6f104d"),
    "cec-audio-control": ("__AUDIO_HASH__", "ecb0bfcb1c898bbdc6034e40e04c5eea85088df9d6e02e156e26a953c755cb7f"),
    "session.py": ("__SESSION_HASH__", "400fc7558e0ee5df1cda81f12e9dfeb04e1264c922f2c938a550d02510c4923c"),
}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def build():
    src = (root / 'installer/manage.sh').read_bytes()
    unit = (root / 'installer/fremont-cec.service').read_bytes()
    ko = (root / 'cros-ec-cec.ko').read_bytes()
    payloads = {}
    packed = {}
    for name, (marker, checksum) in programs.items():
        if name.endswith(".py"):
            payloads[name] = (root / 'userspace' / name).read_bytes()
        else:
            packed[name] = (root / 'userspace' / (name + '.xz')).read_bytes()
            payloads[name] = lzma.decompress(packed[name])
        if digest(payloads[name]) != checksum or src.count(marker.encode()) != 1:
            raise SystemExit(f"Unexpected payload or template marker for {name}")
        src = src.replace(marker.encode(), checksum.encode())
    if digest(ko) != expected:
        raise SystemExit("Unexpected driver binary / 模块校验失败")
    if src.count(b'__KO_HASH__') != 1 or b'\r' in src + unit:
        raise SystemExit("Invalid template or line endings / 模板或换行符异常")
    src = src.replace(b'__KO_HASH__', expected.encode())
    ctrl = src + b'\nmain "$@"\n'
    script = src + b'\nunpack_payload() {\n'
    for name, data in [('manage', ctrl), ('service', unit), ('cros-ec-cec.ko', ko),
                       *payloads.items()]:
        decompress = " | xz -dc" if name in packed else ""
        script += f"""    base64 -d <<'PAYLOAD'{decompress} > "$1/{name}"
""".encode()
        script += base64.encodebytes(packed.get(name, data))
        script += f"""PAYLOAD
    checkhash "$1/{name}" {digest(data)} || die "Invalid payload {name}." "内嵌文件 {name} 校验失败。"
""".encode()
    # Include the license texts even in a single-file download.
    notices = b'\n'.join((root / name).read_bytes() for name in
                         ('COPYING', 'userspace/COPYING.LESSER', 'userspace/COPYING.MIT',
                          'userspace/THIRD-PARTY.txt'))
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
