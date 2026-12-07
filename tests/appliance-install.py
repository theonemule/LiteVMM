#!/usr/bin/env python3
"""Boot the actual ISO, install on an empty disk, eject it, and verify native KVM."""
import os, pathlib, re, secrets, subprocess, sys, tempfile, time
import pexpect

iso = str(pathlib.Path(sys.argv[1]).resolve())
mode = sys.argv[2]
assert mode in ('bios', 'uefi-usb')
uefi = mode != 'bios'
assert pathlib.Path(iso).is_file()
assert os.access('/dev/kvm', os.R_OK | os.W_OK), 'Physical KVM runner required'
password = secrets.token_hex(20)
prompt = r'#\s*(?:\x1b\[[0-9;]*[A-Za-z])*$'
out = pathlib.Path('dist/appliance-test') / mode
out.mkdir(parents=True, exist_ok=True)

def run(q, command, timeout=120):
    marker = '__LITEVMM_' + secrets.token_hex(6) + '__'
    q.sendline(command + '; printf "\\n%s:%s\\n" ' + marker + ' "$?"')
    q.expect(re.escape(marker) + r':([0-9]+)\r*\n', timeout=timeout)
    assert q.match.group(1) == '0', 'Guest command returned a nonzero status'
    q.expect(prompt, timeout=30)

def launch(disk, media, log):
    (disk.parent/'qmp.sock').unlink(missing_ok=True)
    args = ['-enable-kvm','-cpu','host','-machine','q35','-m','4096','-smp','2',
            '-display','none','-monitor','none','-serial','stdio','-no-reboot',
            '-nic','none','-qmp',f'unix:{disk.parent}/qmp.sock,server=on,wait=off']
    if uefi:
        # Start with fresh NVRAM on both boots: prove the removable-media path
        # works without a saved boot entry, including the installed disk.
        import shutil
        vars_path = disk.parent / ('media-vars.fd' if media else 'disk-vars.fd')
        shutil.copyfile('/usr/share/OVMF/OVMF_VARS_4M.fd',vars_path)
        args += ['-drive','if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd',
                 '-drive',f'if=pflash,format=raw,file={vars_path}',
                 '-drive',f'if=none,id=target,file={disk},format=qcow2',
                 '-device','virtio-blk-pci,drive=target,bootindex=2']
        if media:
            # ISO bytes presented as a USB mass-storage disk, NOT a CD-ROM.
            # Snapshot protects the immutable source image from guest writes.
            usb = disk.parent / 'usb.img'
            shutil.copyfile(iso, usb)
            with usb.open('r+b') as f:
                f.truncate(max(2*1024**3, usb.stat().st_size + 128*1024**2))
            args += ['-device','qemu-xhci,id=xhci',
                     '-drive',f'if=none,id=installusb,file={usb},format=raw,snapshot=on',
                     '-device','usb-storage,bus=xhci.0,drive=installusb,bootindex=1']
    else:
        args += ['-drive',f'file={disk},format=qcow2,if=virtio']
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
            # The first interactive prompt must be the actual wizard, not login.
            q.expect('Boot mode: '+('UEFI' if uefi else 'BIOS'),timeout=600)
            q.expect('Target disk',timeout=120)
            # Save the actual VGA framebuffer before touching any input.
            # No fragile cross-console timing assumption or simulated login.
            import json, socket
            with socket.socket(socket.AF_UNIX) as mon:
                mon.connect(str(disk.parent/'qmp.sock'))
                stream=mon.makefile('rwb')
                json.loads(stream.readline())
                def qmp(name, args=None):
                    request={'execute':name}
                    if args is not None: request['arguments']=args
                    stream.write((json.dumps(request)+'\n').encode()); stream.flush()
                    while True:
                        reply=json.loads(stream.readline())
                        if 'event' in reply: continue
                        assert 'return' in reply, reply
                        return reply['return']
                qmp('qmp_capabilities')
                time.sleep(2)
                qmp('screendump',{'filename':str((out/'wizard.ppm').resolve())})
            assert (out/'wizard.ppm').stat().st_size > 1024
            q.sendline('cancel')
            q.expect('Invalid or cancelled disk selection',timeout=30)
            q.expect('Press Enter to retry'); q.sendline('')
            q.expect('Target disk',timeout=120)
            if uefi:
                q.sendline('/dev/sda')
                q.expect('Selected disk is mounted or in use',timeout=30)
                q.expect('Press Enter to retry'); q.sendline('')
                q.expect('Target disk',timeout=120)
            q.sendline('/dev/vda')
            q.expect('Type ERASE to confirm:'); q.sendline('NO')
            q.expect('Cancelled; disk unchanged',timeout=30)
            q.expect('Press Enter to retry'); q.sendline('')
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
            i=q.expect([r'(?is)erase.*continue.*\(y/n\)',r'SUCCESS: LiteVMM installed to /dev/vda',r'ERROR: Disk installation failed\.',r'ERROR: (?:Cannot|Live GRUB|Unexpected live GRUB)[^\r\n]*'],timeout=900)
            if i >= 2: raise RuntimeError('Installer reported failure: '+q.match.group(0))
            if i==0:
                q.sendline('y')
                if q.expect(['SUCCESS: LiteVMM installed to /dev/vda','ERROR: Disk installation failed.'],timeout=900):
                    raise RuntimeError('Installer reported disk installation failure')
            q.expect('press Enter to shut down',timeout=30)
            q.sendline('')
            q.expect(pexpect.EOF,timeout=120)
        finally:
            q.close(force=True)
    with (out/'installed.log').open('w',buffering=1) as log:
        q=launch(disk, False, log)
        try:
            q.expect(r'login:\s*',timeout=600); q.sendline('root')
            q.expect(r'(?i)password:',timeout=60)
            q.sendline('')
            q.expect(r'(?i)login incorrect',timeout=30)
            q.expect(r'login:\s*',timeout=60); q.sendline('root')
            q.expect(r'(?i)password:',timeout=60)
            q.logfile_read=None; q.sendline(password); q.expect(prompt,timeout=60); q.logfile_read=log
            run(q,'for i in $(seq 1 120); do [ "$(cat /etc/litevmm-installed)" = complete ] && break; sleep 5; done; cat /var/log/litevmm-firstboot.log; test "$(cat /etc/litevmm-installed)" = complete',timeout=660)
            run(q, 'test -s /etc/inittab && ! grep -q litevmm-console /etc/inittab')
            if uefi:
                run(q,'test -d /sys/firmware/efi && test ! -b /dev/sda && ! grep -q "^disable_trigger=1" /etc/update-grub.conf 2>/dev/null && test -s /boot/grub/grub.cfg && find /boot -iname bootx64.efi | grep -q .')
            else:
                run(q,'test ! -d /sys/firmware/efi')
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
    print(f'PASS [{mode}]: offline ISO disk install, installed boot, authenticated API, real nested KVM lifecycle, no Docker')
