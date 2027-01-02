#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Recreate the two release ZIPs and asset checksums without installing anything."""
import argparse
import hashlib
from pathlib import Path
import stat
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from build import build, root

VERSION = 'v1.3.0'
DESKTOP = f'Fremont-CEC-3.9.10-{VERSION}'
SOURCE = f'Fremont-CEC-userspace-source-{VERSION}'
INPUTS = {
    'cecd-src.tar': '196b20a55dbcd3361ed67f92130058bd7a48d98e7a3dd3a50379e706f7e1e6ad',
    'cecd-0.3.0-2.src.tar.gz': '17cbf7826e1596a5b68f7b6112cd08325455c91f5c81cea67d7c139f9f09d00f',
    'audio-src.tar': 'bae7e9632dc1872bd09fd5c7934979e4b3dc5ee49a2417589577393bebc4a986',
    'cec-audio-control-0.1.0-7.src.tar.gz': 'd4cce1c98dfeb5c542038d5c7236f6a8e5faa41597b962d99e931cbd40a58330',
}


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def manifest(files):
    return ''.join(f'{checksum(files[name])}  {name}\n' for name in sorted(files)).encode()


def checked(path, expected):
    data = path.read_bytes()
    if path.is_symlink() or checksum(data) != expected:
        raise SystemExit(f'Unexpected file: {path}')
    return data


def archive(dest, prefix, files):
    path = dest / (prefix + '.zip')
    with ZipFile(path, 'x') as z:
        for name, data in sorted(files.items()):
            entry = ZipInfo(f'{prefix}/{name}', (2027, 1, 2, 0, 0, 0))
            entry.create_system = 3
            executable = name.endswith(('.sh', '.desktop', '.py')) and name != 'installer/manage.sh'
            entry.external_attr = (stat.S_IFREG | (0o755 if executable else 0o644)) << 16
            z.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(path) as z:
        if z.testzip() or len(z.infolist()) != len(files):
            raise SystemExit(f'Bad ZIP: {path}')
        for name, data in files.items():
            if z.read(f'{prefix}/{name}') != data:
                raise SystemExit(f'ZIP content mismatch: {name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sources', type=Path, help='sources/ in the dedicated userspace source ZIP')
    parser.add_argument('output', type=Path, help='New directory for the release assets')
    args = parser.parse_args()
    desktop = {}
    sums = (root / 'SHA256SUMS').read_bytes()
    for line in sums.decode().splitlines():
        digest, name = line.split('  ', 1)
        path = root / name
        if not path.resolve().is_relative_to(root) or path.relative_to(root).as_posix() != name:
            raise SystemExit(f'Unexpected manifest entry: {name}')
        desktop[name] = checked(path, digest)
    if manifest(desktop) != sums or build() != desktop['install.sh']:
        raise SystemExit('Recheck the installer and SHA256SUMS')
    desktop['SHA256SUMS'] = sums
    source = {f'sources/{name}': checked(args.sources / name, value)
              for name, value in INPUTS.items()}
    for name in ('COPYING.LESSER', 'COPYING.MIT', 'README.md', 'THIRD-PARTY.txt',
                 'device.patch', 'compat.patch', 'routing.patch', 'fremont.rs', 'audio.rs', 'session.py',
                 'test_session.py', 'rebuild.py'):
        source[name] = desktop['userspace/' + name]
    for name in ('cecd-src.tar', 'audio-src.tar'):
        if desktop['userspace/sources/' + name] != source['sources/' + name]:
            raise SystemExit(f'Upstream source mismatch: {name}')
    source['COPYING'] = desktop['COPYING']
    source['SHA256SUMS'] = manifest(source)
    dest = args.output
    dest.mkdir()
    archive(dest, DESKTOP, desktop)
    archive(dest, SOURCE, source)
    for name in ('install.sh', 'rollback.sh', 'uninstall.sh', 'cros-ec-cec.ko'):
        (dest / name).write_bytes(desktop[name])
    assets = {p.name: p.read_bytes() for p in dest.iterdir()}
    (dest / 'SHA256SUMS.txt').write_bytes(manifest(assets))
    print(manifest(assets).decode(), end='')


if __name__ == '__main__':
    main()
