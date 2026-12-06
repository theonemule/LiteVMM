#!/usr/bin/env python3
"""Write or verify synthetic recovery markers on the disposable firewall."""
import pathlib, pexpect, sys
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
mode,marker=sys.argv[1:]
assert mode in ('write','check') and marker in ('replicated','after-mirror')
q=pexpect.spawn('socat',['-','UNIX-CONNECT:/var/lib/vmapi/vms/qual-firewall/runtime/serial.sock'],encoding='utf-8',timeout=30)
q.setecho(False)
try:
    q.sendline('')
    if q.expect([r'login:\s*',r'#\s*(?:\x1b\[6n)?'])==0:
        q.sendline('root');q.expect(r'#\s*(?:\x1b\[6n)?')
    command=("printf '%s\\n' "+marker+" >/etc/litefwm/qualification-marker && sync" if mode=='write' else "grep -Fxq "+marker+" /etc/litefwm/qualification-marker")
    q.sendline("test -f /etc/litefwm/installed && "+command+"; rc=$?; echo __MARKER_''RC__$rc")
    q.expect(r'__MARKER_RC__(\d+)\r+\n')
    assert q.match.group(1)=='0',q.before
    print('MARKER_PASS '+mode+' '+marker)
finally:
    q.close()
