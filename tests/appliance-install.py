#!/usr/bin/env python3
"""Boot the actual ISO, install on an empty disk, eject it, and verify native KVM."""
import os, pathlib, re, secrets, subprocess, sys, tempfile, time
import pexpect

iso = str(pathlib.Path(sys.argv[1]).resolve())
assert pathlib.Path(iso).is_file()
assert os.access('/dev/kvm', os.R_OK | os.W_OK), 'Physical KVM runner required'
password = secrets.token_hex(20)
prompt = r'#\s*(?:\x1b\[[0-9;]*[A-Za-z])*$'
out = pathlib.Path('dist/appliance-test')
out.mkdir(parents=True, exist_ok=True)

def run(q, command, timeout=120):
    marker = '__LITEVMM_' + secrets.token_hex(6) + '__'
    q.sendline(command + '; printf "\\n%s:%s\\n" ' + marker + ' "$?"')
    q.expect(re.escape(marker) + r':([0-9]+)\r*\n', timeout=timeout)
    assert q.match.group(1) == '0', 'Guest command returned a nonzero status'
    q.expect(prompt, timeout=30)

def launch(disk, media, log):
    args = ['-enable-kvm','-cpu','host','-machine','q35','-m','4096','-smp','2',
            '-display','none','-monitor','none','-serial','stdio','-no-reboot',
            '-nic','none','-drive',f'file={disk},format=qcow2,if=virtio']
    if media:
        args += ['-cdrom',iso,'-boot','d']
    else:
        args += ['-boot','c']
    q=pexpect.spawn('qemu-system-x86_64',args,encoding='utf-8',codec_errors='ignore',timeout=120)
    q.setecho(False)
    q.logfile_read=log
    return q

with tempfile.TemporaryDirectory(prefix='litevmm-iso-') as tmp:
    disk=pathlib.Path(tmp)/'target.qcow2'
    subprocess.run(['qemu-img','create','-f','qcow2',str(disk),'16G'],check=True)
    with (out/'install.log').open('w',buffering=1) as log:
        q=launch(disk, True, log)
        try:
            q.expect(r'login:\s*',timeout=600)
            q.sendline('root')
            q.expect(prompt,timeout=120)
            q.sendline('setup-litevmm')
            q.expect('Target disk',timeout=120); q.sendline('/dev/vda')
            q.expect('Type ERASE to confirm:'); q.sendline('ERASE')
            q.expect('Hostname'); q.sendline('iso-qual')
            q.expect(r'(?i)new password:',timeout=60)
            q.logfile_read=None
            q.sendline(password)
            q.expect(r'(?i)(retype|repeat).*password:',timeout=60); q.sendline(password)
            q.logfile_read=log
            q.expect('Management NIC for DHCP'); q.sendline('')
            q.expect('Web administrator username'); q.sendline('admin')
            q.expect(r'(?i)new password:',timeout=60)
            q.logfile_read=None
            q.sendline(password)
            q.expect(r'(?i)re-type new password:',timeout=60); q.sendline(password)
            q.logfile_read=log
            i=q.expect([r'(?is)erase.*continue.*\(y/n\)',r'SUCCESS: LiteVMM installed to /dev/vda'],timeout=900)
            if i==0:
                q.sendline('y'); q.expect('SUCCESS: LiteVMM installed to /dev/vda',timeout=900)
            q.expect(prompt)
            q.sendline('poweroff')
            q.expect(pexpect.EOF,timeout=120)
        finally:
            q.close(force=True)
    with (out/'installed.log').open('w',buffering=1) as log:
        q=launch(disk, False, log)
        try:
            q.expect(r'login:\s*',timeout=600); q.sendline('root')
            q.expect(r'(?i)password:',timeout=60)
            q.logfile_read=None; q.sendline(password); q.expect(prompt,timeout=60); q.logfile_read=log
            run(q,'for i in $(seq 1 120); do [ "$(cat /etc/litevmm-installed)" = complete ] && break; sleep 5; done; cat /var/log/litevmm-firstboot.log; test "$(cat /etc/litevmm-installed)" = complete',timeout=660)
            run(q,'test -c /dev/kvm && test "$(uname -m)" = x86_64 && ! command -v docker')
            run(q,'test "$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:5186/api/system)" = 401')
            q.logfile_read=None
            try:
                run(q, f'curl -fsS -u admin:{password} http://127.0.0.1:5186/api/system >/dev/null')
            except (pexpect.ExceptionPexpect, AssertionError):
                raise RuntimeError('Authenticated API probe failed') from None
            q.logfile_read=log
            run(q,'vmctl create iso-smoke --memory 256 --cpus 1 --disk 64M --network none --display none')
            run(q,'vmctl start iso-smoke && test "$(vmctl status iso-smoke)" = running')
            run(q, """{ printf '%s\\n' '{"execute":"qmp_capabilities"}' '{"execute":"query-kvm"}'; sleep 1; } | socat -T 3 - UNIX-CONNECT:/var/lib/vmapi/vms/iso-smoke/runtime/qmp.sock | jq -es 'any(.[]; .return.enabled==true and .return.present==true)'""")
            run(q,'vmctl stop iso-smoke --force && vmctl delete iso-smoke')
            q.sendline('poweroff'); q.expect(pexpect.EOF,timeout=120)
        finally:
            q.close(force=True)
    print('PASS: offline ISO disk install, installed boot, authenticated API, real nested KVM lifecycle, no Docker')
