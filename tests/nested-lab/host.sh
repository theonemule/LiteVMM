#!/usr/bin/env bash
# Run as an authorized libvirt user on the physical development host.
# Only unique lab-owned transient domains and volumes are managed.
set -Eeuo pipefail
umask 077
id=${LAB_ID:-litevmm-qual-01}
[[ $id =~ ^litevmm-qual-[a-z0-9-]{1,24}$ ]] || { echo 'Invalid LAB_ID' >&2; exit 1; }
base=${LAB_STATE_ROOT:-$HOME/.local/state/litevmm-nested-lab}
dir="$base/$id"
v(){ virsh -c qemu:///system "$@"; }
owned(){ [[ -f "$dir/owner" && $(cat "$dir/owner") == "$id" ]]; }
guest_ip(){ v domifaddr "$id" --source lease | awk '$3=="ipv4"{sub(/\/.*/,"",$4);print $4;exit}'; }
guest_ssh(){ local ip; ip=$(guest_ip); [[ -n $ip ]] || { echo 'No guest DHCP lease' >&2; return 1; }; ssh -p 2222 -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$dir/known_hosts" -i "$dir/key" root@"$ip" "$@"; }
case ${1:-} in
 prepare)
  [[ $# == 5 ]] || { echo 'prepare CLOUD_QCOW2 SOURCE_TAR REVISION FIREWALL_ISO'; exit 2; }
  [[ ! -e "$dir" ]] || { echo 'Lab state already exists; use status/down'; exit 1; }
  ! v dominfo "$id" >/dev/null 2>&1 || { echo "Domain collision: $id"; exit 1; }
  for f in "$id.qcow2" "$id.iso"; do ! v vol-info --pool default "$f" >/dev/null 2>&1 || { echo "Volume collision: $f"; exit 1; }; done
  test "$(cat /sys/module/kvm_intel/parameters/nested)" = Y
  memory=${LAB_MEMORY_MIB:-6144}; cpus=${LAB_VCPUS:-4}
  [[ $memory =~ ^[0-9]+$ && $cpus =~ ^[0-9]+$ ]] && ((memory>=2048 && memory<=6144 && cpus>=1 && cpus<=4)) || { echo 'Invalid lab sizing'; exit 1; }
  awk -v need="$((memory*1024+3000000))" '/MemAvailable:/{exit !($2>need)}' /proc/meminfo
  [[ $(df -Pk "$HOME" | awk 'END{print $4}') -gt 30000000 ]]
  net=default
  if [[ -n ${LAB_MGMT_OCTET:-} ]]; then
    [[ $LAB_MGMT_OCTET =~ ^23[1-8]$ ]] || { echo 'Use a lab management octet 231-238'; exit 1; }
    net="$id-mgmt"
    ! v net-info "$net" >/dev/null 2>&1 || { echo "Network collision: $net"; exit 1; }
    ! ip -4 route show | grep -Eq "^192\.168\.$LAB_MGMT_OCTET\.0/24 " || { echo 'Management subnet collision'; exit 1; }
    while IFS= read -r n; do
      [[ -z $n ]] && continue
      ! v net-dumpxml "$n" | grep -Fq "192.168.$LAB_MGMT_OCTET." || { echo 'Management subnet already allocated'; exit 1; }
    done < <(v net-list --all --name)
  fi
  mkdir -p "$dir/seed"; printf '%s\n' "$id" >"$dir/owner"
  printf '%s\n' "$net" >"$dir/network"
  if [[ "$net" != default ]]; then
    cat >"$dir/network.xml" <<NET
<network><name>$net</name><forward mode='nat'/><bridge name='vq$LAB_MGMT_OCTET' stp='on' delay='0'/><ip address='192.168.$LAB_MGMT_OCTET.1' netmask='255.255.255.0'><dhcp><range start='192.168.$LAB_MGMT_OCTET.20' end='192.168.$LAB_MGMT_OCTET.40'/></dhcp></ip></network>
NET
  fi
  ssh-keygen -q -t ed25519 -N '' -f "$dir/key"
  cp "$dir/key.pub" "$dir/seed/authorized_keys"
  openssl rand -hex 24 >"$dir/seed/api-password"
  printf 'user = "lab:%s"\n' "$(cat "$dir/seed/api-password")" >"$dir/api-curl"
  cp "$2" "$dir/disk.qcow2"; qemu-img resize "$dir/disk.qcow2" 28G
  cp "$3" "$dir/seed/source.tar"; printf '%s\n' "$4" >"$dir/seed/source-revision"
  cp "$5" "$dir/seed/firewall.iso"
  (cd "$dir/seed"; sha256sum source.tar firewall.iso >SHA256SUMS)
  cp "$(dirname "$0")/guest-bootstrap.sh" "$dir/seed/user-data"
  printf 'instance-id: %s\nlocal-hostname: %s\n' "$id" "$id" >"$dir/seed/meta-data"
  genisoimage -quiet -output "$dir/seed.iso" -volid cidata -joliet -rock "$dir/seed"
  rm -rf "$dir/seed"
  cat >"$dir/domain.xml" <<XML
<domain type='kvm'><name>$id</name><memory unit='MiB'>$memory</memory><vcpu>$cpus</vcpu><os><type arch='x86_64'>hvm</type><boot dev='hd'/></os><features><acpi/><apic/></features><cpu mode='host-passthrough' migratable='off'><feature policy='require' name='vmx'/></cpu><devices><disk type='file' device='disk'><driver name='qemu' type='qcow2'/><source file='/var/lib/libvirt/images/$id.qcow2'/><target dev='vda' bus='virtio'/></disk><disk type='file' device='cdrom'><driver name='qemu' type='raw'/><source file='/var/lib/libvirt/images/$id.iso'/><target dev='sda' bus='sata'/><readonly/></disk><interface type='network'><source network='$net'/><model type='virtio'/></interface><serial type='pty'><target port='0'/></serial><console type='pty'><target type='serial' port='0'/></console></devices></domain>
XML
  ;;
 upload)
  owned || exit 1
  for f in "$id.qcow2" "$id.iso"; do ! v vol-info --pool default "$f" >/dev/null 2>&1 || { echo "Volume exists: $f"; exit 1; }; done
  v vol-create-as default "$id.qcow2" 28G --format qcow2; touch "$dir/disk-owned"
  v vol-upload --pool default "$id.qcow2" "$dir/disk.qcow2"
  v vol-create-as default "$id.iso" "$(stat -c %s "$dir/seed.iso")" --format raw; touch "$dir/iso-owned"
  v vol-upload --pool default "$id.iso" "$dir/seed.iso"
  ;;
 start)
  owned && [[ -f "$dir/disk-owned" && -f "$dir/iso-owned" ]] || exit 1
  ! v dominfo "$id" >/dev/null 2>&1 || { echo 'Domain already exists'; exit 1; }
  net=$(cat "$dir/network" 2>/dev/null || echo default)
  if [[ "$net" != default ]]; then
    ! v net-info "$net" >/dev/null 2>&1 || { echo "Network collision: $net"; exit 1; }
    v net-create "$dir/network.xml"
    v net-uuid "$net" >"$dir/network-uuid"
  fi
  v create "$dir/domain.xml"
  v domuuid "$id" >"$dir/domain-uuid"
  ;;
 status)
  owned || exit 1
  v dominfo "$id" | head -12
  guest_ip
  guest_ssh 'if test -f /var/lib/litevmm-lab-bootstrap.exit; then cat /var/lib/litevmm-lab-bootstrap.exit; fi; tail -12 /var/log/litevmm-lab-bootstrap.log' || true
  ;;
 ssh) owned || exit 1; shift; guest_ssh "$@" ;;
 down)
  owned || exit 1
  if v dominfo "$id" >/dev/null 2>&1; then
    [[ -f "$dir/domain-uuid" && $(v domuuid "$id") == "$(cat "$dir/domain-uuid")" ]] || { echo 'Domain ownership mismatch'; exit 1; }
    v destroy "$id"
  fi
  for spec in "disk-owned:$id.qcow2" "iso-owned:$id.iso"; do marker=${spec%%:*}; vol=${spec#*:}; if [[ -f "$dir/$marker" ]] && v vol-info --pool default "$vol" >/dev/null 2>&1; then v vol-delete --pool default "$vol"; fi; done
  net=$(cat "$dir/network" 2>/dev/null || echo default)
  if [[ "$net" != default ]] && v net-info "$net" >/dev/null 2>&1; then
    [[ -f "$dir/network-uuid" && $(v net-uuid "$net") == "$(cat "$dir/network-uuid")" ]] || { echo 'Network ownership mismatch'; exit 1; }
    v net-destroy "$net"
  fi
  rm -f "$dir/key" "$dir/key.pub" "$dir/known_hosts" "$dir/disk.qcow2" "$dir/seed.iso" "$dir/api-curl"
  ! v dominfo "$id" >/dev/null 2>&1
  for f in "$id.qcow2" "$id.iso"; do ! v vol-info --pool default "$f" >/dev/null 2>&1 || exit 1; done
  echo "Lab resources removed; state/evidence retained: $dir"
  ;;
 *) echo 'Usage: host.sh prepare CLOUD_QCOW2 SOURCE_TAR REVISION FIREWALL_ISO | upload | start | status | ssh COMMAND | down'; exit 2;;
esac
