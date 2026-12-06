#!/usr/bin/env python3
"""Verify disk boot and configure the explicit test-only forwarding rule."""
import json, os, pathlib, subprocess, pexpect, re
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
root=pathlib.Path('/var/lib/vmapi/vms/qual-firewall')
conf=json.loads(subprocess.check_output(['curl','-fsS','-K','/root/.litevmm-curl','http://127.0.0.1:5186/api/vms/qual-firewall']))['config']
assert not conf['ISO'] and conf['BOOT_ORDER']=='c'
q=pexpect.spawn('socat',['-','UNIX-CONNECT:'+str(root/'runtime/serial.sock')],encoding='utf-8',timeout=30)
q.setecho(False)
def check(command):
    q.sendline(command+"; rc=$?; echo __CHECK_''RC__$rc")
    q.expect(r'__CHECK_RC__(\d+)\r+\n')
    output=q.before
    assert q.match.group(1)=='0', output
    return output
try:
    q.sendline('')
    if q.expect([r'login:\s*',r'#\s*(?:\x1b\[6n)?'])==0:
        q.sendline('root')
        q.expect(r'#\s*(?:\x1b\[6n)?')
    print(check("test -f /etc/litefwm/installed && test -b /dev/vda1 && test -b /dev/vda2 && df -h / && ip -4 -br addr"))
    names=[]
    for i in (0,1):
        mac=conf[f'NIC_{i}_MAC']
        out=check("for p in /sys/class/net/*; do [ \"$(cat \"$p/address\")\" != '"+mac+"' ] || echo __NIC_''NAME__$(basename \"$p\"); done")
        names.append(re.search(r'__NIC_NAME__([a-zA-Z0-9_.-]+)\r',out).group(1))
    wan,lan=names
    print(check('test "$(cat /proc/sys/net/ipv4/ip_forward)" = 1'))
    print(check("if command -v nft >/dev/null && nft list table inet litefw >/dev/null 2>&1; then nft list chain inet litefw LFW_SNAT | grep -F 'oifname \""+wan+"\" masquerade'; else iptables -t nat -S LFW_SNAT | grep -F -- '-o "+wan+" -j MASQUERADE'; fi"))
    rule=json.dumps({"chain":"forward","action":"accept","in":lan,"out":wan,"description":"Isolated nested lab LAN to WAN"},separators=(',',':'))
    if '--configure' in __import__('sys').argv:
        print(check("lfwctl op rule.add '"+rule+"' | jq -e '.ok == true'"))
    print("FIREWALL_DISK_AND_FORWARDING_VERIFIED")
finally:
    q.close()
