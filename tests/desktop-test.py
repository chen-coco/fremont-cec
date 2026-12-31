#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise Desktop Entry dispatch with a fake sudo. Requires PyGObject in the test environment."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from gi.repository import GLib
try:
    from gi.repository import GioUnix as Desktop
except ImportError:
    from gi.repository import Gio as Desktop

assert __debug__ and os.geteuid() != 0, "Run unprivileged without -O"
repo = Path(__file__).resolve().parents[1]
actions = ['install', 'status', 'confirm', 'rollback', 'uninstall']
cases = 0
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp) / "Steam Machine 测试 % & ' (Fremont) #1"
    desktop = root / 'desktop'
    shutil.copytree(repo/'desktop', desktop)
    scripts = sorted(desktop.glob('*.desktop'))
    assert len(scripts) == len(actions)
    log = Path(tmp) / 'called.json'
    fake = Path(tmp) / 'mock-sudo'
    fake.write_text("""#!/usr/bin/python3 -I
import json,sys,os
with open(os.environ['QA_CALL'],'w') as f:
    json.dump(sys.argv[1:],f)
""")
    fake.chmod(0o700)
    launch = desktop / 'launch.sh'
    src = launch.read_text()
    assert src.count('/usr/bin/sudo --') == 1
    launch.write_text(src.replace('/usr/bin/sudo --', f'"{fake}" --'))
    install = root / 'install.sh'
    shutil.copyfile(repo / 'install.sh', install)
    checksum = hashlib.sha256(install.read_bytes()).hexdigest()
    (root / 'SHA256SUMS').write_text(f'{checksum}  install.sh\n')
    for entry, action in zip(scripts, actions):
        info = Desktop.DesktopAppInfo.new_from_filename(str(entry))
        assert info.get_boolean('Terminal')
        translations = GLib.KeyFile.new()
        translations.load_from_file(str(entry), GLib.KeyFileFlags.KEEP_TRANSLATIONS)
        for key in ('Name', 'Comment'):
            en = translations.get_locale_string('Desktop Entry', key, 'en_US')
            zh = translations.get_locale_string('Desktop Entry', key, 'zh_CN')
            assert en and en != zh and any('\u4e00' <= c <= '\u9fff' for c in zh)
        parsed, argv = GLib.shell_parse_argv(info.get_string('Exec'))
        assert parsed and argv[-2:] == ['%k', action] and argv[:3] == ['/usr/bin/python3', '-I', '-c']
        for path in (str(entry), entry.as_uri()):
            for locale, lang in [('en_US.UTF-8', 'en'), ('zh_CN.UTF-8', 'zh-CN')]:
                env = dict(LANG=locale, PATH='/usr/bin:/bin', QA_CALL=str(log))
                log.unlink(missing_ok=True)
                cmd = [path if arg == '%k' else arg for arg in argv]
                r = subprocess.run(cmd, cwd=tmp, env=env, stdin=subprocess.DEVNULL,
                                   capture_output=True, text=True, timeout=10)
                assert r.returncode == 0, (action, r.stdout, r.stderr)
                call = json.loads(log.read_text())
                assert call == ['--', '/usr/bin/bash', str(install), '--lang', lang, action], call
                assert ('密码' in r.stdout) == (lang == 'zh-CN')
                cases += 1
    print(f'PASS {cases} desktop actions / languages / paths and file URIs with a mocked privilege prompt')
    for damage in ['modified','missing']:
        if damage == 'modified':
            install.write_text("Tampered test fixture")
        else:
            install.unlink()
        log.unlink(missing_ok=True)
        r = subprocess.run(cmd, cwd=tmp, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True)
        assert r.returncode != 0 and not log.exists()
        assert ('校验失败' if damage == 'modified' else '完整解压') in r.stdout
    print('PASS altered or missing installer stopped before invoking sudo')
