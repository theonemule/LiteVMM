#!/usr/bin/env bash
# Run only on the disposable L1 guest. Uses the installed API to create L2 VMs.
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && -f /root/.litevmm-curl ]] || { echo 'Not a qualified lab guest' >&2; exit 1; }
[[ $(cat /var/lib/litevmm-lab-bootstrap.exit) == 0 ]]
api(){ curl --max-time 120 -fsS -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
post(){ api "$1" -X POST -d "${2:-}"; }
case ${1:-} in
 health)
  test -c /dev/kvm
  api / | jq -e '.'
  [[ $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5186/api/) == 401 ]]
  api /vms | jq -e 'type=="array"'
  echo 'AUTHENTICATED_NATIVE_API_PASS'
  ;;
 create)
  [[ $(api /vms | jq 'length') == 0 ]] || { echo 'Nonempty lab VM inventory; abort create' >&2; exit 1; }
  for br in qwan qlan qvlan; do
    post /networks "name=$br&manual=true&persist=true" | jq -e --arg n "$br" '.name==$n'
    test -d "/sys/class/net/$br/bridge"
    ! ip -4 addr show dev "$br" | grep -q 'inet '
    ! ip route show default | grep -q "dev $br"
  done
  api /images/litefw-candidate.iso -X PUT --data-binary @/mnt/litevmm-payload/firewall.iso -H 'Content-Type: application/octet-stream'
  sha256sum /var/lib/vmapi/isos/litefw-candidate.iso
  (cd /mnt/litevmm-payload; sha256sum firewall.iso)
  [[ $(sha256sum /var/lib/vmapi/isos/litefw-candidate.iso | cut -d' ' -f1) == $(sha256sum /mnt/litevmm-payload/firewall.iso | cut -d' ' -f1) ]]
  post /vms 'name=qual-firewall&memory_mb=1536&vcpus=2&disk_size=6G&iso=litefw-candidate.iso&network=bridge&bridge=qwan&boot=dc&display=vnc&cpu=host' | jq -e '.name=="qual-firewall" and .state=="stopped"'
  post /vms/qual-firewall/nics 'mode=bridge&bridge=qlan&model=virtio-net-pci' | jq -e '.index==1'
  post /vms/qual-firewall/nics 'mode=bridge&bridge=qvlan&model=virtio-net-pci' | jq -e '.index==2'
  api /vms/qual-firewall | jq .
  qemu-img info /var/lib/vmapi/disks/qual-firewall/disk0.qcow2
  echo 'FIREWALL_VM_CREATED_VIA_API'
  ;;
 start)
  post /vms/qual-firewall/start | jq -e '.state=="running"'
  api /vms/qual-firewall | jq -e '.state=="running"'
  { printf '%s\n' '{"execute":"qmp_capabilities"}'; sleep .1; printf '%s\n' '{"execute":"query-kvm"}' '{"execute":"query-status"}'; sleep .2; } | socat -T 2 - UNIX-CONNECT:/var/lib/vmapi/vms/qual-firewall/runtime/qmp.sock | tee /var/log/litevmm-lab-qmp.log
  jq -es 'any(.[]; .return.enabled==true and .return.present==true)' /var/log/litevmm-lab-qmp.log
  jq -es 'any(.[]; .return.status=="running")' /var/log/litevmm-lab-qmp.log
  echo 'NESTED_FIREWALL_KVM_RUNNING'
  ;;
 disk-boot)
  [[ $(cat /var/log/litevmm-lab-firewall-install.exit) == 0 ]]
  post /vms/qual-firewall/stop force=true | jq -e '.state=="stopped"'
  api /vms/qual-firewall -X PATCH -d 'field=iso&value=' | jq -e '.config.ISO==""'
  api /vms/qual-firewall -X PATCH -d 'field=boot&value=c' | jq -e '.config.BOOT_ORDER=="c"'
  post /vms/qual-firewall/start | jq -e '.state=="running"'
  api /vms/qual-firewall | jq -e '.state=="running" and .config.ISO=="" and .config.BOOT_ORDER=="c"'
  ;;
 *) echo 'Usage: guest-acceptance.sh health|create|start|disk-boot' >&2; exit 2;;
esac
