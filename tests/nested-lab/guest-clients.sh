#!/usr/bin/env bash
# Provision real isolated WAN/LAN client VMs through the installed LiteVMM API.
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && -f /root/qual-client.qcow2 ]]
api(){ curl --max-time 120 -fsS -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
case ${1:-} in
 wan) name=qual-wan; bridge=qwan; addr=10.77.0.1/24;;
 lan) name=qual-lan; bridge=qlan; addr=10.88.0.10/24;;
 *) echo 'Usage: guest-clients.sh wan|lan'; exit 2;;
esac
if [[ ${2:-} != retry ]]; then
api /vms -X POST -d "name=$name&memory_mb=768&vcpus=1&disk_size=1G&network=bridge&bridge=$bridge&boot=c&display=none&cpu=host" | jq -e --arg n "$name" '.name==$n'
api "/vms/$name/disks/0" -X DELETE -d delete_file=true
api "/vms/$name/disks/import/client.qcow2?format=qcow2&bus=virtio" -X PUT --data-binary @/root/qual-client.qcow2 -H 'Content-Type: application/octet-stream' | jq -e '.index==0'
api "/vms/$name/disks/0" -X PATCH -d 'field=size&value=2G'
else
  api "/vms/$name/stop" -X POST -d force=true | jq -e '.state=="stopped"'
fi
user_data=$(cat <<SCRIPT
#!/bin/sh
exec >/dev/ttyS0 2>&1
set -ex
ip link set eth0 up
ip addr flush dev eth0
ip addr add $addr dev eth0
SCRIPT
)
if [[ $1 == wan ]]; then
 user_data+=$'\nmkdir -p /tmp/qual-http\necho LITEFW-WAN-REACHABLE >/tmp/qual-http/index.html\nnohup python3 -m http.server 8088 --bind 10.77.0.1 --directory /tmp/qual-http >/var/log/qual-http.log 2>&1 &\necho WAN_CLIENT_READY'
else
 user_data+=$'\nip route replace default via 10.88.0.1\necho LAN_CLIENT_READY\nfor n in $(seq 1 30); do if wget -q -T 2 -O - http://10.77.0.1:8088/ | grep -qx LITEFW-WAN-REACHABLE; then echo FIREWALL_ROUTING_PASS; for i in $(seq 1 20); do echo FIREWALL_ROUTING_PASS; sleep 3; done; exit 0; fi; sleep 2; done\necho FIREWALL_ROUTING_FAIL; exit 1'
fi
api "/vms/$name/cloud-init" -X PUT --data-urlencode "user_data=$user_data" --data-urlencode "hostname=$name" | jq -e '.enabled==true'
api "/vms/$name/start" -X POST -d '' | jq -e '.state=="running"'
echo "$name created and started via API"
