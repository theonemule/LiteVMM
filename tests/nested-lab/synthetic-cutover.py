#!/usr/bin/env python3
"""Test-only translator for a deliberately narrow synthetic pfSense-shaped XML fixture.
Independent Linux reference gateway, not a pfSense binary or general importer.
"""
import hashlib, ipaddress, json, pathlib, re, shlex, subprocess, sys, xml.etree.ElementTree as ET
import pexpect
BASE='http://127.0.0.1:5186/api'
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
def api(path,*args):
    return json.loads(subprocess.check_output(['curl','-fsS','--max-time','120','-K','/root/.litevmm-curl',BASE+path,*args]))
def post(path,data=''): return api(path,'-X','POST','-d',data)
fixture=pathlib.Path('/root/synthetic-pfsense.xml')
x=ET.parse(fixture).getroot()
assert x.tag=='pfsense'
def val(path):
    t=x.findtext(path); assert t is not None and re.fullmatch(r'[A-Za-z0-9_. :/-]+',t),path
    return t
ips={k:str(ipaddress.IPv4Interface(val('interfaces/'+k+'/ipaddr')+'/'+val('interfaces/'+k+'/subnet'))) for k in ('wan','lan','opt1')}
addr={k:v.split('/')[0] for k,v in ips.items()}
assert ips=={'wan':'10.77.0.2/24','lan':'10.88.0.1/24','opt1':'10.89.0.1/24'}
vlan=int(val('vlans/vlan/tag')); assert vlan==200
domain=val('system/domain'); dnsname=val('unbound/hosts/host'); dnsip=str(ipaddress.IPv4Address(val('unbound/hosts/ip')))
leaseip=str(ipaddress.IPv4Address(val('dhcpd/lan/staticmap/ipaddr')))
mac=api('/vms/qual-lan')['config']['NIC_0_MAC']; assert re.fullmatch(r'([0-9a-f]{2}:){5}[0-9a-f]{2}',mac)
assert val('dhcpd/lan/staticmap/mac')=='LAB_CLIENT_MAC'
ranges={k:[str(ipaddress.IPv4Address(val('dhcpd/'+k+'/range/'+e))) for e in ('from','to')] for k in ('lan','opt1')}
assert val('filter/rule/type')=='pass' and val('filter/rule/interface')=='lan' and val('filter/rule/destination/network')=='wan'
assert val('nat/outbound/mode')=='automatic' and val('nat/rule/protocol')=='tcp'
port=int(val('nat/rule/destination/port')); target=str(ipaddress.IPv4Address(val('nat/rule/target'))); targetport=int(val('nat/rule/local-port'))
assert target==leaseip and 1<=port<=65535 and 1<=targetport<=65535
def stopped(name): return api('/vms/'+name)['state']=='stopped'
def console():
    q=pexpect.spawn('socat',['-','UNIX-CONNECT:/var/lib/vmapi/vms/qual-firewall/runtime/serial.sock'],encoding='utf-8',timeout=45)
    q.setecho(False); q.sendline('')
    if q.expect([r'login:\s*',r'#\s*(?:\x1b\[6n)?'])==0:
        q.sendline('root');q.expect(r'#\s*(?:\x1b\[6n)?')
    return q
def command(q,cmd):
    q.sendline(cmd+"; rc=$?; echo __MIG_''RC__$rc")
    q.expect(r'__MIG_RC__(\d+)\r+\n')
    assert q.match.group(1)=='0',q.before
    return q.before
mode=sys.argv[1]
if mode=='reference':
    assert stopped('qual-firewall')
    if not stopped('qual-reference'): post('/vms/qual-reference/stop','force=true')
    c=api('/vms/qual-reference')['config']
    assert c['NIC_0_MODE']=='nat' and 'NIC_1_MODE' not in c
    api('/vms/qual-reference/nics/0','-X','DELETE')
    for i,br in enumerate(('qwan','qlan','qvlan')):
        assert post('/vms/qual-reference/nics','mode=bridge&bridge='+br)['index']==i
    c=api('/vms/qual-reference')['config']
    names=[]
    for i in range(3):
        m=c[f'NIC_{i}_MAC']; assert re.fullmatch(r'([0-9a-f]{2}:){5}[0-9a-f]{2}',m)
        names.append(m)
    lines=['#!/bin/sh','exec >/dev/ttyS0 2>&1','set -ex','modprobe 8021q || true']
    for i,k in enumerate(('wan','lan','opt1')):
        lines += [f'if{i}=$(for p in /sys/class/net/*; do [ "$(cat "$p/address")" != "{names[i]}" ] || basename "$p"; done)',f'test -n "$if{i}"',f'ip link set "$if{i}" up',f'ip -4 addr flush dev "$if{i}"']
    lines += [f'ip addr add {ips["wan"]} dev "$if0"',f'ip addr add {ips["lan"]} dev "$if1"',f'ip link add link "$if2" name trunk.{vlan} type vlan id {vlan}',f'ip link set trunk.{vlan} up',f'ip addr add {ips["opt1"]} dev trunk.{vlan}','sysctl -w net.ipv4.ip_forward=1',
      'iptables -F','iptables -t nat -F','iptables -P INPUT DROP','iptables -P FORWARD DROP','iptables -A INPUT -i lo -j ACCEPT','iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT',
      'iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT','iptables -A FORWARD -i "$if1" -o "$if0" -j ACCEPT','iptables -A FORWARD -m conntrack --ctstate DNAT -j ACCEPT','iptables -t nat -A POSTROUTING -o "$if0" -j MASQUERADE',f'iptables -t nat -A PREROUTING -i "$if0" -d {addr["wan"]} -p tcp --dport {port} -j DNAT --to-destination {target}:{targetport}']
    for n in ('"$if1"',f'trunk.{vlan}'):
        for proto,prt in [('udp',67),('udp',53),('tcp',53)]:
            lines.append(f'iptables -A INPUT -i {n} -p {proto} --dport {prt} -j ACCEPT')
        lines.append(f'iptables -A INPUT -i {n} -p icmp -j ACCEPT')
    lines += ['cat >/tmp/qual-dnsmasq.conf <<EOF','no-resolv','bind-interfaces','interface=$if1',f'interface=trunk.{vlan}',f'domain={domain}',f'host-record={dnsname}.{domain},{dnsip}',f'dhcp-host={mac},{leaseip},qual-lan']
    for k in ('lan','opt1'):
        lines += [f'dhcp-range=set:{k},{ranges[k][0]},{ranges[k][1]},255.255.255.0,1h',f'dhcp-option=tag:{k},option:router,{addr[k]}',f'dhcp-option=tag:{k},option:dns-server,{addr[k]}']
    lines+=['EOF','dnsmasq --test --conf-file=/tmp/qual-dnsmasq.conf','dnsmasq --conf-file=/tmp/qual-dnsmasq.conf','for n in $(seq 1 100); do echo REFERENCE_POLICY_READY; sleep 3; done']
    api('/vms/qual-reference/cloud-init','-X','PUT','--data-urlencode','user_data='+'\n'.join(lines),'--data-urlencode','hostname=qual-reference')
    post('/vms/qual-reference/start')
    print('REFERENCE_STARTED',hashlib.sha256(fixture.read_bytes()).hexdigest())
elif mode=='candidate':
    assert stopped('qual-reference')
    assert api('/vms/qual-firewall')['state']=='running'
    q=console()
    c=api('/vms/qual-firewall')['config']
    try:
        names=[]
        for i in range(3):
            m=c[f'NIC_{i}_MAC']
            out=command(q,'for p in /sys/class/net/*; do [ "$(cat "$p/address")" != '+shlex.quote(m)+' ] || echo __NIC_\'\'NAME__$(basename "$p"); done')
            names.append(re.search(r'__NIC_NAME__([a-zA-Z0-9_.-]+)\r',out).group(1))
        wan,lan,trunk=names
        def op(n,b): return command(q,'lfwctl op '+n+' '+shlex.quote(json.dumps(b,separators=(',',':')))+" | jq -e '.ok'")
        for k,n in [('lan',lan),('opt1',trunk+'.'+str(vlan))]:
            op('dhcpd.set',dict(interface=n,enabled=True,start=ranges[k][0],end=ranges[k][1],router=addr[k],dns=[addr[k]]))
        op('dns.set',dict(domain=domain,upstream=[],hosts=[dict(name=dnsname,ip=dnsip)]))
        # Existing reservation was built by the original lab; independently verify it matches the imported XML.
        command(q,'lfwctl state | jq -e '+shlex.quote('.dhcp.reservations | any(.[]; .ip=="'+leaseip+'" and .mac=="'+mac+'")'))
        rules=[dict(chain='forward',action='accept',**{'in':lan,'out':wan},src='10.88.0.0/24',description=val('filter/rule/descr'),id='',origin=-1,changed=True,managed=True)]
        forwards=[dict(**{'in':wan},proto='tcp',port=str(port),to=target,toPort=str(targetport),description=val('nat/rule/descr'),id='',origin=-1,changed=True,managed=True)]
        draft=json.dumps(dict(rules=rules,forwards=forwards),separators=(',',':'))
        command(q,"lfwctl state | jq -c '.firewall | {rules:[.rules[]|{id,chain,raw,managed}],forwards:[.forwards[]|{id,raw,managed}]}' >/tmp/qual-base.json && jq -cn --slurpfile b /tmp/qual-base.json --argjson d "+shlex.quote(draft)+" '$d + {baseline:$b[0]}' >/tmp/qual-draft.json")
        command(q,"lfwctl op firewall.batch < /tmp/qual-draft.json >/tmp/qual-applied.json && jq -e '.ok' /tmp/qual-applied.json")
        command(q,"lfwctl op firewall.confirm \"$(jq -c '{token:.result.token}' /tmp/qual-applied.json)\" | jq -e '.ok'")
        print('SYNTHETIC_CANDIDATE_IMPORT_PASS',hashlib.sha256(fixture.read_bytes()).hexdigest())
    finally: q.close()
else: raise SystemExit('reference or candidate')
