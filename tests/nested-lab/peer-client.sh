#!/usr/bin/env bash
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && -f /root/qual-client.qcow2 ]]
api(){ curl -fsS --max-time 120 -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
name=qual-peer-client
if [[ ${1:-} == retry ]]; then
  api "/vms/$name/stop" -X POST -d force=true | jq -e '.state=="stopped"'
else
api /vms -X POST -d "name=$name&memory_mb=512&vcpus=1&disk_size=1G&network=bridge&bridge=qlan&boot=c&display=none&cpu=host" | jq -e --arg n "$name" '.name==$n'
api "/vms/$name/disks/0" -X DELETE -d delete_file=true
api "/vms/$name/disks/import/client.qcow2?format=qcow2&bus=virtio" -X PUT --data-binary @/root/qual-client.qcow2 -H 'Content-Type: application/octet-stream' | jq -e '.index==0'
api "/vms/$name/disks/0" -X PATCH -d 'field=size&value=2G'
fi
seed=$(cat <<'SCRIPT'
#!/bin/sh
exec >/dev/ttyS0 2>&1
set -eu
ip link set eth0 up
ip -4 addr flush dev eth0
udhcpc -i eth0 -n -q -t 8 -T 2
ip -4 -o addr show dev eth0 | grep -E '10\.88\.0\.1[0-5][0-9]/24'
ping -c2 -W2 10.88.0.1
nslookup testhost.qual.test 10.88.0.1 | grep -q '10.88.0.123'
python3 - <<'PY'
import urllib.request, urllib.error
try:
    urllib.request.urlopen('http://10.88.0.1/',timeout=5)
except urllib.error.HTTPError as e:
    assert e.code==401,e.code
else:
    raise AssertionError('Expected unauthenticated UI to reject access')
PY
for i in $(seq 1 100); do echo PEER_LAN_DHCP_DNS_AUTH_PASS; sleep 3; done
SCRIPT
)
api "/vms/$name/cloud-init" -X PUT --data-urlencode "user_data=$seed" --data-urlencode "hostname=$name" | jq -e '.enabled==true'
api "/vms/$name/start" -X POST -d '' | jq -e '.state=="running"'
