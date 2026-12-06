#!/usr/bin/env bash
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && -f /root/qual-client.qcow2 ]]
api(){ curl -fsS --max-time 120 -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
reject(){ local path=$1; shift; local code; code=$(curl -sS --max-time 15 -K /root/.litevmm-curl -o /tmp/qual-reject.json -w '%{http_code}' "http://127.0.0.1:5186/api$path" "$@"); [[ $code =~ ^4[0-9][0-9]$ ]]; jq -e '.error' /tmp/qual-reject.json >/dev/null; echo "REJECT_PASS $path HTTP=$code"; }
name=qual-life
case ${1:-} in
 create)
  api /vms | jq -e 'all(.[]; .name!="qual-life")'
  api /networks -X POST -d 'name=qlife&manual=true&persist=true' | jq -e '.name=="qlife"'
  reject /vms -X POST -d 'name=bad/name&memory_mb=512'
  reject /vms -X POST -d 'name=qual-invalid&vlan=4095&network=bridge&bridge=qlife'
  api /vms -X POST -d "name=$name&memory_mb=512&vcpus=1&disk_size=1G&network=bridge&bridge=qlife&vlan=200&display=vnc&boot=c&cpu=host&autostart=true" | jq -e '.config.MEMORY_MB==512 and .config.VCPUS==1 and .config.NIC_0_VLAN==200'
  reject /vms -X POST -d "name=$name"
  reject "/vms/$name" -X PATCH -d 'field=memory_mb&value=0'
  api "/vms/$name" -X PATCH -d 'field=memory_mb&value=640' | jq -e '.config.MEMORY_MB==640'
  api "/vms/$name" -X PATCH -d 'field=vcpus&value=2' | jq -e '.config.VCPUS==2'
  api "/vms/$name/disks/0" -X DELETE -d delete_file=true
  api "/vms/$name/disks/import/client.qcow2?format=qcow2&bus=virtio" -X PUT --data-binary @/root/qual-client.qcow2 -H 'Content-Type: application/octet-stream' | jq -e '.index==0'
  api "/vms/$name/disks/0" -X PATCH -d 'field=size&value=2G'
  api "/vms/$name/nics" -X POST -d 'mode=bridge&bridge=qlife&vlan=201' | jq -e '.index==1'
  api "/vms/$name/nics/1" -X PATCH -d 'field=vlan&value=202' | jq -e '.updated'
  api "/vms/$name/nics/1" -X DELETE | jq -e '.deleted'
  api "/vms/$name/cloud-init" -X PUT --data-urlencode $'user_data=#!/bin/sh\nexec >/dev/ttyS0 2>&1\nfor i in $(seq 1 100); do echo LIFECYCLE_CLOUD_INIT_PASS; sleep 3; done' --data-urlencode "hostname=$name" | jq -e '.enabled'
  api "/vms/$name/start" -X POST -d '' | jq -e '.state=="running"'
  reject "/vms/$name" -X DELETE
  reject "/vms/$name" -X PATCH -d 'field=memory_mb&value=768'
  api "/vms/$name/console" | jq -e '.vnc_port>0'
  api "/vms/$name/console/session" -X POST -d '' | jq -e '.vnc_port>0 and (.token|length>0)'
  api "/vms/$name/console/session" -X DELETE | jq -e '.stopped'
  bridge vlan show | tee /var/log/qual-life-vlans.log
  grep -Eq '200 PVID Egress Untagged' /var/log/qual-life-vlans.log
  echo LIFECYCLE_CREATE_PASS;;
 verify)
  api "/vms/$name" | jq -e '.state=="running" and .config.MEMORY_MB==640 and .config.VCPUS==2 and .config.NIC_0_VLAN==200 and .config.AUTOSTART==true'
  { printf '%s\n' '{"execute":"qmp_capabilities"}' '{"execute":"query-kvm"}'; sleep .2; } | socat -T 2 - UNIX-CONNECT:/var/lib/vmapi/vms/$name/runtime/qmp.sock | jq -es 'any(.[]; .return.enabled==true and .return.present==true)'
  test -d /sys/class/net/qlife/bridge
  echo LIFECYCLE_PERSISTENCE_PASS;;
 reboot)
  api "/vms/$name/reboot" -X POST -d '' | jq -e '.rebooted'
  api "/vms/$name" | jq -e '.state=="running"'
  echo LIFECYCLE_REBOOT_PASS;;
 cleanup)
  api "/vms/$name/stop" -X POST -d force=true | jq -e '.state=="stopped"'
  api "/vms/$name" -X DELETE | jq -e '.deleted'
  api /networks -X DELETE -d name=qlife | jq -e '.deleted'
  api /vms | jq -e 'all(.[]; .name!="qual-life")'
  [[ ! -e /var/lib/vmapi/vms/$name && ! -e /var/lib/vmapi/disks/$name && ! -e /sys/class/net/qlife ]]
  echo LIFECYCLE_CLEANUP_PASS;;
 *) exit 2;;
esac
