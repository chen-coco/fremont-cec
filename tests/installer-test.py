#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Non-root installer integration test. Real payload extraction and state transitions.
All device paths are relocated. Never modprobe or contact systemd on the host.
"""
from pathlib import Path
import base64, hashlib, os, re, shutil, subprocess, tempfile
assert os.geteuid() != 0, "Run the test unprivileged"
assert __debug__
dist = Path(__file__).resolve().parents[1]
raw = (dist / "install.sh").read_text()
items = re.findall(r'<<\'PAYLOAD\'\n([A-Za-z0-9+/=\n]+)\nPAYLOAD',raw)
assert len(items) == 3
ctrl,service,ko = [base64.b64decode(i) for i in items]
assert ko == (dist/'cros-ec-cec.ko').read_bytes()
assert service == (dist/'installer/fremont-cec.service').read_bytes()
assert ctrl == (dist/'installer/manage.sh').read_bytes().replace(b'__KO_HASH__',hashlib.sha256(ko).hexdigest().encode()) + b'\nmain "$@"\n'
print('PASS offline payload matches source, unit and tested module')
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
m=mk('sys/module/cros_ec_cec')
d=root/'var/lib/fremont-cec'
u=root/'etc/systemd/system/fremont-cec.service'
link=u.parent/'multi-user.target.wants'/u.name
mk('var/lib')
mk('etc/systemd/system/multi-user.target.wants')
mk('run/systemd/system')
mk('dev').joinpath('cec0').symlink_to('/dev/null')
device=mk('sys/devices/platform/cros-ec-cec.0/cec0')
mk('sys/devices/platform/cros-ec-cec.0/driver').joinpath('module').symlink_to(m)
mk('sys/bus/cec/devices').joinpath('cec0').symlink_to(device)
write('sys/class/dmi/id/sys_vendor','Valve')
write('sys/class/dmi/id/product_name','Fremont')
write('proc/sys/kernel/modules_disabled','0')
write('proc/sys/kernel/random/boot_id','abc')
token='BB4E55917AAF56D16A06438'
def original():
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
echo 1.1.0-fremont > "$M/version"
echo 0 > "$M/refcnt"
if [[ $FAIL == probe ]]; then rm -f "$T/dev/cec0"; fi''')
exe('sync','[[ $FAIL != sync ]]')
exe('sleep',':')
def relocate(s):
    s=s.replace('export PATH=/usr/bin:',f'export PATH={binpath}:/usr/sbin:/usr/bin:')
    s=re.sub(r'^ORIG=.*$',f'ORIG={stocksha}',s,flags=re.M)
    s=re.sub(r'(?<![a-zA-Z0-9_])/(var/lib|sys|etc/systemd|dev|proc|run|usr/lib/modules)/',
             lambda z:str(root)+z[0],s)
    s=s.replace('== 0:700','== '+str(os.geteuid())+':700').replace('$EUID == 0','$EUID != 0')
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
    assert link.resolve()==u and (d/'armed').read_text().strip()=='trial', (link.resolve(),u,(d/'armed').read_text(),(root/'calls').read_text()[-1000:])
    (d/'manage').write_text(relocate(ctrl.decode()))
def intact():
    assert stock.read_bytes() == b'test-stock' and (m/'srcversion').read_text().strip()==token
def clean():
    assert not d.exists() and not link.is_symlink() and not u.exists()
assert 'one boot' in run('--help')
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
print('PASS existing different build left intact, including trial state')
run('confirm',ok=False,installed=True)
run('boot',installed=True)
assert not (d/'armed').exists() and (m/'version').is_file()
assert '1.1.0-fremont' in run('status',installed=True)
original()
run('boot',installed=True)
intact()
print('PASS one boot trial, premature confirmation rejected, next boot uses original')
run('trial',installed=True)
run('boot',installed=True)
write('proc/sys/kernel/random/boot_id','xyz')
run('confirm',installed=True,ok=False)
write('proc/sys/kernel/random/boot_id','abc')
(d/'cros-ec-cec.ko').write_bytes(b'changed')
run('confirm',installed=True,ok=False)
(d/'cros-ec-cec.ko').write_bytes(ko)
assert '已确认' in run(['--lang','zh-CN','confirm'],installed=True)
assert (d/'armed').read_text().strip()=='persistent'
original()
run('boot',installed=True)
assert (m/'version').is_file() and (d/'armed').exists()
assert 'Patch disabled' in run('rollback',installed=True)
run('confirm',ok=False,installed=True)
assert not (d/'armed').exists() and not link.is_symlink() and (d/'manage').exists()
original()
run('boot',installed=True)
intact()
print('PASS confirmation, persistent boot, rollback and retained files')
for fail in ('insert','probe','remove','logged-in','busy','upgrade','tamper'):
    run('trial',installed=True)
    if fail=='busy': (m/'refcnt').write_text('1')
    if fail=='tamper': (d/'cros-ec-cec.ko').write_bytes(b'bad')
    run('boot',fail,False,rel='changed' if fail=='upgrade' else k,installed=True)
    assert not (d/'armed').exists()
    intact()
    original()
    if fail=='tamper': (d/'cros-ec-cec.ko').write_bytes(ko)
    print('PASS original kept/restored after',fail)
for upgrade in ('kernel','replaced-stock','signature'):
    run('trial',installed=True)
    run('boot',installed=True)
    run('confirm',installed=True)
    original()
    before=(root/'calls').read_text()
    if upgrade=='replaced-stock': stock.write_text('repackaged-stock')
    flag=write('sys/module/module/parameters/sig_enforce','Y' if upgrade=='signature' else 'N')
    run('boot',ok=False,rel='next' if upgrade=='kernel' else k,installed=True)
    after=(root/'calls').read_text()[len(before):]
    assert not any('/'+cmd+' ' in after for cmd in ('rmmod','insmod','modprobe'))
    assert not (d/'armed').exists() and (d/'consumed').read_text().strip()=='persistent'
    stock.write_text('test-stock')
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
