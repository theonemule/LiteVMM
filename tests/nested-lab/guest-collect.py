#!/usr/bin/env python3
"""Read complete, actual client test results without leaving serial readers."""
import pathlib, re, sys, pexpect
assert pathlib.Path('/etc/litevmm-lab/source-revision').is_file()
stage=sys.argv[1] if len(sys.argv)>1 else 'cycle'
assert re.fullmatch('[a-z0-9-]{1,30}',stage)
for name,expected in [('wan',3),('lan',4),('vlan',4)]:
    q=pexpect.spawn('socat',['-','UNIX-CONNECT:/var/lib/vmapi/vms/qual-'+name+'/runtime/serial.sock'],encoding='utf-8',timeout=180)
    try:
        q.expect(r'QUAL_RESULTS_BEGIN\r+\n')
        q.expect(r'QUAL_RESULTS_END\r+\n')
        lines=[x.strip() for x in q.before.splitlines() if x.strip()]
        pathlib.Path('/var/log/qual-'+name+'-'+stage+'.log').write_text('\n'.join(lines)+'\n')
        print(name,flush=True)
        print('\n'.join(lines),flush=True)
        assert len(lines)==expected and all(x.startswith('PASS ') for x in lines),lines
    finally: q.close()
print('NETWORK_11_OF_11_PASS '+stage)
