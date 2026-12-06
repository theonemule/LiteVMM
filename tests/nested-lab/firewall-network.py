#!/usr/bin/env python3
"""Configure the isolated test appliance via its actual serial console."""
import json, pathlib, subprocess, pexpect, shlex, re
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
conf=json.loads(subprocess.check_output(['curl','-fsS','-K','/root/.litevmm-curl','http://127.0.0.1:5186/api/vms/qual-firewall']))['config']
assert [conf[f'NIC_{i}_BRIDGE'] for i in range(3)]==['qwan','qlan','qvlan']
q=pexpect.spawn('socat',['-','UNIX-CONNECT:/var/lib/vmapi/vms/qual-firewall/runtime/serial.sock'],encoding='utf-8',timeout=45)
q.setecho(False)
def check(cmd):
    q.sendline(cmd+"; rc=$?; echo __NET_''RC__$rc")
    q.expect(r'__NET_RC__(\d+)\r+\n')
    assert q.match.group(1)=='0',q.before
    return q.before
def op(name,body):
    check('lfwctl op '+name+' '+shlex.quote(json.dumps(body,separators=(',',':')))+" | jq -e '.ok == true'")
    print('PASS operation '+name,flush=True)
try:
    q.sendline('')
    if q.expect([r'login:\s*',r'#\s*(?:\x1b\[6n)?'])==0:
        q.sendline('root');q.expect(r'#\s*(?:\x1b\[6n)?')
    names=[]
    for i in range(3):
        mac=conf[f'NIC_{i}_MAC']
        out=check("for p in /sys/class/net/*; do [ \"$(cat \"$p/address\")\" != '"+mac+"' ] || echo __NIC_''NAME__$(basename \"$p\"); done")
        names.append(re.search(r'__NIC_NAME__([a-zA-Z0-9_.-]+)\r',out).group(1))
    wan,lan,trunk=names
    check('test -f /etc/litefwm/installed')
    op('dhcpd.set',dict(interface=lan,enabled=True,start='10.88.0.100',end='10.88.0.150',router='10.88.0.1',dns=['10.88.0.1'],domain='qual.test'))
    op('reservation.add',dict(mac=json.loads(subprocess.check_output(['curl','-fsS','-K','/root/.litevmm-curl','http://127.0.0.1:5186/api/vms/qual-lan']))['config']['NIC_0_MAC'],ip='10.88.0.110',hostname='qual-lan'))
    op('dns.set',dict(domain='qual.test',upstream=[],hosts=[dict(name='testhost',ip='10.88.0.123')]))
    op('forward.add',{'in':wan,'proto':'tcp','port':'9090','to':'10.88.0.110','toPort':'8080','description':'Nested test DNAT'})
    op('vlan.create',dict(parent=trunk,vid=200,name=trunk+'.200'))
    op('segment.set',dict(interface=trunk+'.200',role='lan',label='Lab VLAN 200',mode='static',addresses=['10.89.0.1/24']))
    op('dhcpd.set',dict(interface=trunk+'.200',enabled=True,start='10.89.0.100',end='10.89.0.150',router='10.89.0.1',dns=['10.89.0.1']))
    print(check('ip -4 -br addr; dnsmasq --test; if command -v nft >/dev/null && nft list table inet litefw >/dev/null 2>&1; then nft list chain inet litefw FORWARD; else iptables -S FORWARD; fi'))
finally:
    q.close()
