#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Non-root installer integration test. Real payload extraction and state transitions.
All device paths are relocated. Never modprobe or contact systemd on the host.
"""
from pathlib import Path
import base64, hashlib, lzma, os, re, shutil, subprocess, tempfile
assert os.geteuid() != 0, "Run the test unprivileged"
assert __debug__
dist = Path(__file__).resolve().parents[1]
raw = (dist / "install.sh").read_text()
items = re.findall(r'<<\'PAYLOAD\'[^\n]*\n([A-Za-z0-9+/=\n]+)\nPAYLOAD',raw)
assert len(items) == 6
ctrl,service,ko,packed,audio_xz,session = [base64.b64decode(i) for i in items]
cecd = lzma.decompress(packed)
audio = lzma.decompress(audio_xz)
assert audio_xz == (dist/'userspace/cec-audio-control.xz').read_bytes()
assert session == (dist/'userspace/session.py').read_bytes()
assert hashlib.sha256(audio).hexdigest() == 'ecb0bfcb1c898bbdc6034e40e04c5eea85088df9d6e02e156e26a953c755cb7f'
assert packed == (dist/'userspace/cecd.xz').read_bytes()
assert hashlib.sha256(cecd).hexdigest() == 'a32125514f3ca664f67456f91c1b7847d31ae7519ea2fe87646e8469fa6f104d'
assert hashlib.sha256(ko).hexdigest() == '07ba59e26b29fd42eff334ba527601b9bb282ee770dfb3d9ead35697f8d3e2b6'
assert ko == (dist/'cros-ec-cec.ko').read_bytes()
assert service == (dist/'installer/fremont-cec.service').read_bytes()
template = (dist/'installer/manage.sh').read_bytes()
for marker,blob in [(b'__KO_HASH__',ko),(b'__CECD_HASH__',cecd),
                    (b'__AUDIO_HASH__',audio),(b'__SESSION_HASH__',session)]:
    template = template.replace(marker,hashlib.sha256(blob).hexdigest().encode())
assert ctrl == template + b'\nmain "$@"\n'
print('PASS offline payload matches source, unit, tested driver and daemon')
tmp = tempfile.TemporaryDirectory()
root = Path(tmp.name)
def write(p,txt):
    f = root/p
    f.parent.mkdir(parents=True,exist_ok=True)
    f.write_text(txt)
    return f
def mk(p):
    f=root/p
    f.mkdir(exist_ok=True,parents=True)
    return f
k=re.search('^K=(.+)$',raw,re.M)[1]
stock = write('usr/lib/modules/'+k+'/kernel/drivers/media/cec/platform/cros-ec/cros-ec-cec.ko.zst','test-stock')
stocksha=hashlib.sha256(stock.read_bytes()).hexdigest()
components = {'ORIG_CECD':write('usr/bin/cecd','stock daemon'),
              'ORIG_AUDIO':write('usr/bin/cec-audio-control','stock audio'),
              'ORIG_UNIT':write('usr/lib/systemd/user/cecd.service','stock unit'),
              'ORIG_AUDIO_UNIT':write('usr/lib/systemd/user/cec-audio-control.service','stock audio unit'),
              'ORIG_SOCKET':write('usr/lib/systemd/user/cec-audio-control.socket','stock socket'),
              'ORIG_MANAGER_UNIT':write('usr/lib/systemd/user/steamos-manager.service','stock manager unit')}
fingerprints = {key:hashlib.sha256(f.read_bytes()).hexdigest() for key,f in components.items()}
m=mk('sys/module/cros_ec_cec')
d=root/'var/lib/fremont-cec'
runtime=root/'run/fremont-cec'
profile=root/'run/systemd/user/cecd.service.d/95-fremont-cec.conf'
process=mk('proc/4321')/'exe'
process.symlink_to(runtime/'cecd')
audio_process=mk('proc/4322')/'exe'
audio_process.symlink_to(runtime/'cec-audio-control')
helper_process=mk('proc/4323')/'exe'
helper_process.symlink_to('/usr/bin/python3')
userunits=root/'run/systemd/user'
session_unit=userunits/'fremont-cec-session.service'
audio_profile=userunits/'cec-audio-control.service.d/95-fremont-cec.conf'
manager_profile=userunits/'steamos-manager.service.d/95-fremont-cec.conf'
profiles=[profile,session_unit,audio_profile,manager_profile]
u=root/'etc/systemd/system/fremont-cec.service'
link=u.parent/'multi-user.target.wants'/u.name
mk('var/lib')
mk('etc/systemd/system/multi-user.target.wants')
mk('run/systemd/system')
mk('dev').joinpath('cec0').symlink_to('/dev/null')
device=mk('sys/devices/platform/cros-ec-cec.0/cec0')
snapshot=write('sys/devices/platform/cros-ec-cec.0/fremont_link','0 0\n')
mk('sys/devices/platform/cros-ec-cec.0/driver').joinpath('module').symlink_to(m)
mk('sys/bus/cec/devices').joinpath('cec0').symlink_to(device)
write('sys/class/dmi/id/sys_vendor','Valve')
write('sys/class/dmi/id/product_name','Fremont')
write('proc/sys/kernel/modules_disabled','0')
write('proc/sys/kernel/random/boot_id','abc')
token='BB4E55917AAF56D16A06438'
def original():
    for p in profiles: p.unlink(missing_ok=True)
    if runtime.exists():
        for file in ('cecd','cec-audio-control','session.py'):
            (runtime/file).unlink()
        runtime.rmdir()
    m.mkdir(exist_ok=True)
    (m/'version').unlink(missing_ok=True)
    (m/'srcversion').write_text(token)
    (m/'refcnt').write_text('0')
    if not (root/'dev/cec0').is_symlink():
        (root/'dev/cec0').symlink_to('/dev/null')
original()
binpath=mk("bin")
def exe(name,code):
    f=write('bin/'+name,'#!/bin/bash\nset -eu\nprintf "%s %s\\n" "$0" "$*" >>"$T/calls"\n'+code+'\n')
    f.chmod(0o700)
exe('uname', 'if [[ $1 == -m ]]; then echo x86_64; else echo "$REL"; fi')
exe('pgrep', '''case "$1" in
 -x) [[ $FAIL != inactive && $2 == cecd ]] && echo 4321;;
 -fx) [[ $FAIL != nohelper && $2 == *session* ]] && echo 4323;;
 -f) [[ $FAIL != idle-audio && $2 == *cec-audio-control* ]] && echo 4322;;
 *) exit 42;;
esac''')
exe('ln','''if [[ $1 == -T && $FAIL == dropin ]]; then exit 1; fi
if [[ $1 == -T && $FAIL == last-dropin && $3 == */cecd.service.d/* ]]; then exit 1; fi
exec /usr/bin/ln "$@"''')
exe('systemctl', '''case "$1" in
 is-active) [[ $FAIL == logged-in ]];;
 enable) [[ $FAIL != enable ]] && ln -sf "$UNITFILE" "$WANTS";;
 daemon-reload) [[ $FAIL != reload ]];;
 *) exit 88;;
esac''')
modinfo = shutil.which('modinfo', path='/usr/bin:/usr/sbin:/bin:/sbin')
assert modinfo, 'kmod is required for read-only metadata checks'
exe('modinfo','''if [[ $1 == -n ]]; then echo "$STOCK"; exit; fi
if [[ $3 == cros_ec_cec ]]; then set -- "$1" "$2" "$KO"; fi
exec /usr/sbin/modinfo "$@"'''.replace('/usr/sbin/modinfo',modinfo))
exe('rmmod','''[[ $FAIL != remove && $1 == cros_ec_cec ]]
rm -f "$M"/{version,srcversion,refcnt}
rmdir "$M"''')
exe('modprobe','''[[ $1 == cros_ec_cec ]]
mkdir -p "$M"
echo BB4E55917AAF56D16A06438 > "$M/srcversion"
echo 0 > "$M/refcnt"
ln -sf /dev/null "$T/dev/cec0"''')
exe('insmod','''[[ $FAIL != insert && -f $1 && ! -d $M ]]
mkdir -p "$M"
echo 1.1.0-fremont-pa3 > "$M/version"
echo F19BFA18AF920701380A105 > "$M/srcversion"
echo 0 > "$M/refcnt"
if [[ $FAIL == probe ]]; then rm -f "$T/dev/cec0"; fi''')
exe('sync','''[[ $FAIL != sync ]]
if [[ $FAIL == rearm && -f "$T/var/lib/fremont-cec/armed" ]]; then exit 1; fi''')
exe('sleep',':')
def relocate(s):
    s=s.replace('export PATH=/usr/bin:',f'export PATH={binpath}:/usr/sbin:/usr/bin:')
    s=re.sub(r'^ORIG=.*$',f'ORIG={stocksha}',s,flags=re.M)
    for key,checksum in fingerprints.items():
        s=re.sub(r'^'+key+'=.*$',key+'='+checksum,s,flags=re.M)
    s=re.sub(r'(?<![a-zA-Z0-9_])/(var/lib|sys|etc/systemd|etc/xdg|dev|proc|run|usr/lib/modules|usr/lib/systemd|usr/bin/cec[^/ \n"]*)(?=/|\s|")',
             lambda z:str(root)+z[0],s)
    s=s.replace('== 0:7','== '+str(os.geteuid())+':7').replace('$EUID == 0','$EUID != 0')
    return s
script=write('test.sh',relocate(raw))
def run(arg,fail='',ok=True,rel=k,installed=False,language='C.UTF-8'):
    args=[arg] if isinstance(arg,str) else arg
    entry=d/'manage' if installed else script
    env=dict(T=str(root),M=str(m),UNITFILE=str(u),WANTS=str(link),STOCK=str(stock),
             KO=str(dist/'cros-ec-cec.ko'),FAIL=fail,REL=rel,
             PATH='/usr/bin:/bin',INVOCATION_ID='fixture',LANG=language)
    r=subprocess.run(['/usr/bin/bash',entry,*args],env=env,stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT, text=True)
    assert (r.returncode == 0) == ok,(arg,fail,r.returncode,r.stdout)
    return r.stdout
def installed():
    assert (d/'manage').read_bytes() == ctrl
    assert (d/'cros-ec-cec.ko').read_bytes() == ko and u.read_bytes()==service
    assert (d/'cecd').read_bytes() == cecd and not runtime.exists() and not any(p.exists() for p in profiles)
    assert (d/'cec-audio-control').read_bytes() == audio and (d/'session.py').read_bytes() == session
    assert link.resolve()==u and (d/'armed').read_text().strip()=='trial', (link.resolve(),u,(d/'armed').read_text(),(root/'calls').read_text()[-1000:])
    (d/'manage').write_text(relocate(ctrl.decode()))
def intact():
    assert stock.read_bytes() == b'test-stock' and (m/'srcversion').read_text().strip()==token
    assert {key:hashlib.sha256(f.read_bytes()).hexdigest() for key,f in components.items()}==fingerprints
    assert not runtime.exists() and not any(p.exists() for p in profiles)
def combined():
    assert (runtime/'cecd').read_bytes()==cecd
    assert (runtime/'cec-audio-control').read_bytes()==audio
    assert (runtime/'session.py').read_bytes()==session
    assert f'ExecStart={runtime}/cecd -e\n' in profile.read_text()
    assert 'Wants=fremont-cec-session.service' in profile.read_text()
    assert 'ExecStopPost=' in profile.read_text()
    assert f'ExecStart={runtime}/cec-audio-control -d ""' in audio_profile.read_text()
    assert f'ExecStart=/usr/bin/python3 -I -B {runtime}/session.py' in session_unit.read_text()
    assert 'PartOf=cecd.service' in session_unit.read_text()
    assert manager_profile.read_text()=='[Unit]\nAfter=cecd.service\n'
    for p in (runtime, runtime/'cecd',runtime/'cec-audio-control',profile.parent,userunits):
        assert p.stat().st_mode & 0o777 == 0o755, p
    for p in profiles+[runtime/'session.py']:
        assert p.stat().st_mode & 0o777 == 0o644, p
    assert 'Packaged cecd running' in run('status',installed=True)
def clean():
    assert not d.exists() and not link.is_symlink() and not u.exists()
assert 'one boot' in run('--help')
notices=b'\n'.join((dist/p).read_bytes() for p in
                   ('COPYING','userspace/COPYING.LESSER','userspace/COPYING.MIT','userspace/THIRD-PARTY.txt'))
assert subprocess.check_output(['/usr/bin/bash',dist/'install.sh','licenses'])==notices
print('PASS offline notices are accessible without sudo')
assert '试用' in run(['--lang', 'zh-CN', '--help'])
assert '运行内核' in run('status',language='zh_CN.UTF-8')
assert 'Running kernel' in run(['--lang=en','status'],language='zh_CN.UTF-8')
assert '内核不匹配' in run(['install','--lang','zh-CN'],ok=False,rel='different')
assert 'Kernel mismatch' in run('install',ok=False,rel='different')
for wrong in (['install','uninstall'], ['--lang'], ['--lang','fr'], ['boot'],
              ['--lang=en','--lang=zh'], ['--bad'], ['install','--help']):
    run(wrong,ok=False)
    clean()
print('PASS English and Chinese, locale detection, explicit overrides and invalid input')
write('sys/class/dmi/id/product_name','Other')
run('install',ok=False)
write('sys/class/dmi/id/product_name','Fremont')
stock.write_text('mismatch')
run('install',ok=False)
stock.write_text('test-stock')
for path,value in [('sys/kernel/security/lockdown','none [integrity] confidentiality'),
                   ('sys/module/module/parameters/sig_enforce','Y'),
                   ('sys/kernel/security/lsm','capability,loadpin,bpf'),
                   ('proc/sys/kernel/modules_disabled','1')]:
    f=write(path,value)
    run('install',ok=False)
    f.write_text('0')
clean()
print('PASS wrong release, DMI, original hash, lockdown, signature, LoadPin and disabled modules')
extra=mk('sys/bus/cec/devices/cec1')
assert 'single CEC adapter' in run('install',ok=False)
extra.rmdir()
clean()
for f in components.values():
    saved=f.read_bytes()
    f.write_bytes(b'changed')
    run('install',ok=False)
    f.write_bytes(saved)
    clean()
conflict=write('etc/systemd/user/cecd.service.d/10-custom.conf','other')
run('install',ok=False)
assert conflict.read_text()=='other'
conflict.unlink()
for marker in ('fremont-cec-v1', 'fremont-cec-v0.9', 'fremont-cec-v1.1-custom', 'fremont-cec-v1.2'):
    legacy=write('var/lib/fremont-cec/owner',marker)
    assert 'original uninstaller' in run('install',ok=False)
    assert '原版本的卸载方式' in run(['--lang=zh-CN','install'],ok=False)
    assert legacy.read_text()==marker
    legacy.unlink()
other=write('var/lib/fremont-cec/owner','unrelated')
assert 'original uninstaller' not in run('install',ok=False)
assert other.read_text()=='unrelated'
other.unlink()
d.rmdir()
clean()
print('PASS stock daemon, audio and unit checks, conflicting override and legacy installation')
for fail in ('reload','enable','sync'):
    run('install',fail=fail,ok=False)
    clean()
print('PASS installation failures leave no service or payload')
assert '安排下次启动试用一次' in run(['--lang=zh-CN'])
installed()
assert 'Next boot  one trial' in run([],installed=True)
assert '下次启动  试用一次' in run(['--lang','zh-CN'],installed=True)
run('install',ok=False)
(d/'cros-ec-cec.ko').write_bytes(b'older-release')
assert '未覆盖' in run(['--lang=zh-CN','install'],ok=False)
assert (d/'cros-ec-cec.ko').read_bytes()==b'older-release'
assert (d/'armed').read_text().strip()=='trial'
(d/'cros-ec-cec.ko').write_bytes(ko)
(d/'cecd').write_bytes(b'older-daemon')
assert 'Nothing overwritten' in run('install',ok=False)
assert (d/'cecd').read_bytes()==b'older-daemon'
assert (d/'armed').read_text().strip()=='trial'
(d/'cecd').write_bytes(cecd)
print('PASS existing different build left intact, including trial state')
run('confirm',ok=False,installed=True)
run('boot',installed=True)
assert not (d/'armed').exists() and (m/'version').is_file()
assert '1.1.0-fremont-pa3' in run('status',installed=True)
combined()
original()
run('boot',installed=True)
intact()
print('PASS one boot trial, premature confirmation rejected, next boot uses original')
run('trial',installed=True)
run('boot',installed=True)
write('proc/sys/kernel/random/boot_id','xyz')
run('confirm',installed=True,ok=False)
write('proc/sys/kernel/random/boot_id','abc')
run('confirm',fail='inactive',installed=True,ok=False)
run('confirm',fail='nohelper',installed=True,ok=False)
for invalid in ('', 'bad', '1 7', '3 1'):
    snapshot.write_text(invalid)
    assert 'link unavailable' in run('confirm',installed=True,ok=False)
    assert not (d/'armed').exists()
assert 'restart the TV' in run('status',installed=True)
assert '重新连接 HDMI ARC' in run(['--lang=zh-CN','status'],installed=True)
snapshot.write_text('3 4\n')
assert 'restart the TV' not in run('status',installed=True)
run('status',fail='idle-audio',installed=True)
print('PASS latest fault blocks confirmation but historical errors do not')
audio_process.unlink()
audio_process.symlink_to(components['ORIG_AUDIO'])
run('confirm',installed=True,ok=False)
audio_process.unlink()
audio_process.symlink_to(runtime/'cec-audio-control')
process.unlink()
process.symlink_to(components['ORIG_CECD'])
run('confirm',installed=True,ok=False)
assert 'not verified running' in run('status',installed=True)
process.unlink()
process.symlink_to(runtime/'cecd')
for f in (*profiles, runtime/'cecd', d/'cecd', runtime/'cec-audio-control', d/'cec-audio-control',
          runtime/'session.py',d/'session.py'):
    saved=f.read_bytes()
    f.write_bytes(b'changed')
    run('confirm',installed=True,ok=False)
    f.write_bytes(saved)
combined()
print('PASS missing, overridden, modified or inactive CEC 1.4 daemon cannot be confirmed')
(d/'cros-ec-cec.ko').write_bytes(b'changed')
run('confirm',installed=True,ok=False)
(d/'cros-ec-cec.ko').write_bytes(ko)
assert '已确认' in run(['--lang','zh-CN','confirm'],installed=True)
assert (d/'armed').read_text().strip()=='persistent'
original()
run('boot',installed=True)
assert (m/'version').is_file() and (d/'armed').exists()
combined()
assert 'Patch disabled' in run('rollback',installed=True)
run('confirm',ok=False,installed=True)
assert not (d/'armed').exists() and not link.is_symlink() and (d/'manage').exists()
combined()  # No live switch. The next boot drops both temporary files.
original()
run('boot',installed=True)
intact()
print('PASS confirmation, persistent boot, rollback and retained files')
for fail in ('insert','probe','remove','logged-in','busy','upgrade','tamper','daemon','dropin','last-dropin','no-link'):
    run('trial',installed=True)
    if fail=='no-link': snapshot.unlink()
    if fail=='busy': (m/'refcnt').write_text('1')
    if fail=='tamper': (d/'cros-ec-cec.ko').write_bytes(b'bad')
    if fail=='daemon': (d/'cecd').write_bytes(b'bad')
    run('boot',fail,False,rel='changed' if fail=='upgrade' else k,installed=True)
    assert not (d/'armed').exists()
    intact()
    original()
    if fail=='tamper': (d/'cros-ec-cec.ko').write_bytes(ko)
    if fail=='daemon': (d/'cecd').write_bytes(cecd)
    if fail=='no-link': snapshot.write_text('0 0\n')
    print('PASS original kept/restored after',fail)
run('trial',installed=True)
run('boot',installed=True)
run('confirm',installed=True)
original()
run('boot',fail='rearm',ok=False,installed=True)
assert not (d/'armed').exists()
intact()
print('PASS failed persistent save unwinds the runtime profile and restores the stock module')
for upgrade in ('kernel','replaced-stock','signature','daemon','unit','audio'):
    run('trial',installed=True)
    run('boot',installed=True)
    run('confirm',installed=True)
    original()
    before=(root/'calls').read_text()
    if upgrade=='replaced-stock': stock.write_text('repackaged-stock')
    replaced={'daemon':'ORIG_CECD','unit':'ORIG_UNIT','audio':'ORIG_AUDIO'}.get(upgrade)
    if replaced:
        saved=components[replaced].read_bytes()
        components[replaced].write_bytes(b'updated')
    flag=write('sys/module/module/parameters/sig_enforce','Y' if upgrade=='signature' else 'N')
    run('boot',ok=False,rel='next' if upgrade=='kernel' else k,installed=True)
    after=(root/'calls').read_text()[len(before):]
    assert not any('/'+cmd+' ' in after for cmd in ('rmmod','insmod','modprobe'))
    assert not (d/'armed').exists() and (d/'consumed').read_text().strip()=='persistent'
    stock.write_text('test-stock')
    if replaced: components[replaced].write_bytes(saved)
    flag.write_text('N')
    run('boot',installed=True)
    intact()
print('PASS incompatible updates do not touch the running driver or rearm')
assert '已卸载本包' in run(['uninstall','--lang','zh-CN'],installed=True)
assert 'Package absent' in run('uninstall')
clean()
intact()
u.write_text('unrelated')
run('install',ok=False)
run('uninstall',ok=False)
assert u.read_text()=='unrelated'
print('PASS uninstall, repeated uninstall and refusal to overwrite unrelated unit')
print('PASS fixture only, path redirection and mocked kmod/systemd/devices; no host changes')
tmp.cleanup()
