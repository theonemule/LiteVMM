#!/usr/bin/env bash
# Configure actual L2 guests through the installed LiteVMM API.
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && -f /root/qual-client.qcow2 ]]
api(){ curl --max-time 120 -fsS -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
role=${1:?wan,lan,vlan}
case "$role" in
 wan|lan) name=qual-$role; if [[ $(api "/vms/$name" | jq -r .state) == running ]]; then api "/vms/$name/stop" -X POST -d force=true | jq -e '.state=="stopped"'; fi;;
 vlan) name=qual-vlan
  if [[ ${2:-} == retry ]]; then
    if [[ $(api "/vms/$name" | jq -r .state) == running ]]; then api "/vms/$name/stop" -X POST -d force=true | jq -e '.state=="stopped"'; fi
  else
  api /vms -X POST -d "name=$name&memory_mb=512&vcpus=1&disk_size=1G&network=bridge&bridge=qvlan&boot=c&display=none&cpu=host" | jq -e '.name=="qual-vlan"'
  api "/vms/$name/disks/0" -X DELETE -d delete_file=true
  api "/vms/$name/disks/import/client.qcow2?format=qcow2&bus=virtio" -X PUT --data-binary @/root/qual-client.qcow2 -H 'Content-Type: application/octet-stream' | jq -e '.index==0'
  api "/vms/$name/disks/0" -X PATCH -d 'field=size&value=2G'
  fi;;
 *) exit 2;;
esac
user_data=$(cat <<'SCRIPT'
#!/bin/sh
exec >/dev/ttyS0 2>&1
set -u
out=/var/log/qual-results
: >"$out"
result(){ if "$@"; then echo "PASS $*" >>"$out"; else echo "FAIL $*" >>"$out"; fi; }
wait_http(){ for i in $(seq 1 40); do wget -q -T 2 -O - "$1" | grep -qx "$2" && return 0; sleep 2; done; return 1; }
blocked(){ ! wget -q -T 3 -O /dev/null "$1"; }
server(){ mkdir -p /tmp/qual-http; echo "$2" >/tmp/qual-http/index.html; nohup python3 -m http.server "$1" --bind "$3" --directory /tmp/qual-http >/var/log/qual-http.log 2>&1 & }
ip link set eth0 up
ip -4 addr flush dev eth0
SCRIPT
)
case "$role" in
 wan) user_data+=$(printf '\n%s\n' "$(cat <<'SCRIPT'
ip addr add 10.77.0.1/24 dev eth0
ip route replace 10.88.0.0/24 via 10.77.0.2
server 8088 LITEFW-WAN-REACHABLE 10.77.0.1
result wait_http http://10.77.0.2:9090/ LITEFW-LAN-REACHABLE
result blocked http://10.88.0.110:8080/
result blocked http://10.77.0.2:80/
SCRIPT
)");;
 lan) user_data+=$(printf '\n%s\n' "$(cat <<'SCRIPT'
result udhcpc -i eth0 -n -q -t 8 -T 2
lease(){ ip -4 -o addr show dev eth0 | grep -q '10.88.0.110/24'; }
dns(){ nslookup testhost.qual.test 10.88.0.1 | grep -q '10.88.0.123'; }
result lease
result dns
server 8080 LITEFW-LAN-REACHABLE 10.88.0.110
result wait_http http://10.77.0.1:8088/ LITEFW-WAN-REACHABLE
SCRIPT
)");;
 vlan) user_data+=$(printf '\n%s\n' "$(cat <<'SCRIPT'
modprobe 8021q || true
ip link add link eth0 name eth0.200 type vlan id 200
ip link set eth0.200 up
result udhcpc -i eth0.200 -n -q -t 8 -T 2
lease(){ ip -4 -o addr show dev eth0.200 | grep -Eq '10\.89\.0\.1[0-5][0-9]/24'; }
result lease
result ping -c 2 -W 2 10.89.0.1
result blocked http://10.88.0.110:8080/
SCRIPT
)");;
esac
user_data+=$'\nfor i in $(seq 1 100); do echo QUAL_RESULTS_BEGIN; cat "$out"; echo QUAL_RESULTS_END; sleep 3; done'
api "/vms/$name/cloud-init" -X PUT --data-urlencode "user_data=$user_data" --data-urlencode "hostname=$name" | jq -e '.enabled==true'
api "/vms/$name/start" -X POST -d '' | jq -e '.state=="running"'
