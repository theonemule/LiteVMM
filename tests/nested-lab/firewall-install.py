#!/usr/bin/env python3
"""Drive the real LiteFW serial installer in a VM already created by LiteVMM."""
import json, pathlib, re, secrets, sys, pexpect, subprocess, os
root=pathlib.Path('/var/lib/vmapi/vms/qual-firewall')
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
assert root.joinpath('runtime/serial.sock').is_socket()
os.umask(0o077)
password=secrets.token_hex(24)
pathlib.Path('/root/.litefw-qual-curl').write_text(f'user = "labadmin:{password}"\n')
# Discover NICs by MAC instead of assuming Linux enumeration order.
def api(path):
    return json.loads(subprocess.check_output(['curl','-fsS','-K','/root/.litevmm-curl','http://127.0.0.1:5186/api'+path]))
conf=api('/vms/qual-firewall')['config']
assert conf['ISO']=='litefw-candidate.iso' and conf['DISK_0_FILE']=='disk0.qcow2'
assert conf['NIC_0_BRIDGE']=='qwan' and conf['NIC_1_BRIDGE']=='qlan'
q=pexpect.spawn('socat',['-','UNIX-CONNECT:'+str(root/'runtime/serial.sock')],encoding='utf-8',codec_errors='ignore',timeout=60)
q.setecho(False)
log=open('/var/log/litevmm-lab-firewall-install.log','w',buffering=1)
q.logfile_read=log
prompt=r'#(?:[ \t]|\x1b\[[0-9;]*[A-Za-z])*$'
def send(line,expect,timeout=60):
    q.sendline(line); q.expect(expect,timeout=timeout)
try:
    q.sendline('')
    if q.expect([r'login:\s*',prompt],timeout=30)==0:
        send('root',prompt)
    # Prove this is live media, the selected disk is a single blank 6 GiB VM disk.
    send('test ! -e /etc/litefwm/installed && lsblk -dnpo NAME,SIZE,TYPE; echo __DISKS__',r'__DISKS__\r+\n')
    # Query device names with unambiguous markers, not shell command echo.
    for i in (0,1):
        mac=conf[f'NIC_{i}_MAC']
        send("for p in /sys/class/net/*; do [ \"$(cat \"$p/address\")\" != '"+mac+"' ] || echo __IF"+str(i)+"__$(basename \"$p\"); done",r'__IF'+str(i)+r'__([a-zA-Z0-9_.-]+)\r+\n')
        if i==0: wan=q.match.group(1)
        else: lan=q.match.group(1)
    assert wan != lan
    send('LITEFW_INSTALL_SKIP_REGIONAL=1 /usr/sbin/setup-alpine',r'Disk number or device path',90)
    send('/dev/vda',r'WAN adapter \(or none\)',90)
    send(wan,r'LAN adapter \(or none\)',90)
    send(lan,r'WAN mode:',90)
    send('static',r'WAN IPv4/CIDR',90)
    send('10.77.0.2/24',r'WAN gateway',90)
    send('10.77.0.1',r'WAN DNS server',90)
    send('',r'Tag the LAN interface',90)
    send('no',r'LAN IPv4/CIDR',90)
    send('10.88.0.1/24',r'Add or change internet APK mirrors',90)
    send('no',r'Web administrator username',90)
    send('labadmin',r'Web administrator password',90)
    # No logging while entering secrets.
    q.logfile_read=None
    send(password,r'Confirm password',90)
    send(password,r"configured\.",90)
    q.logfile_read=log
    q.expect(r'Type ERASE to partition, format and install LiteFW',90)
    q.sendline('ERASE')
    i=q.expect([r'(?is)erase.*continue.*\(y/n\)',r'SUCCESS: LiteFW installed to /dev/vda'],timeout=600)
    if i==0: send('y',r'SUCCESS: LiteFW installed to /dev/vda',600)
    print('FIREWALL_DISK_INSTALL_PASS',flush=True)
finally:
    q.close()
    log.close()
