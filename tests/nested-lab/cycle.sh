#!/usr/bin/env bash
# One isolated end-to-end native KVM qualification cycle, run on L0.
set -Eeuo pipefail
umask 077
root=$(cd "$(dirname "$0")" && pwd)
h="$root/host.sh"
id=${LAB_ID:?set a new LAB_ID}
base=${LAB_STATE_ROOT:-$HOME/.local/state/litevmm-nested-lab}
d="$base/$id"
v(){ virsh -c qemu:///system "$@"; }
owned(){ [[ -f "$d/owner" && $(cat "$d/owner") == "$id" ]]; }
sshg(){ bash "$h" ssh "$@"; }
wait_for(){ local seconds=$1; shift; local end=$((SECONDS+seconds)); until "$@"; do ((SECONDS<end)) || { echo "Deadline exceeded: $*" >&2; return 1; }; sleep 4; done; }
ready(){ sshg 'test "$(cat /var/lib/litevmm-lab-bootstrap.exit 2>/dev/null)" = 0' >/dev/null 2>&1; }
stage(){ printf '\n=== %s ===\n' "$*"; }
collect(){
  owned || return 0
  mkdir -p "$d/evidence"
  sshg 'cat /etc/litevmm-lab/source-revision; cat /proc/sys/kernel/random/boot_id; curl -fsS -K /root/.litevmm-curl http://127.0.0.1:5186/api/vms' >"$d/evidence/final-inventory.txt" 2>&1 || true
  for f in litevmm-lab-bootstrap.exit litevmm-lab-firewall-install.exit litevmm-lab-qmp.log qual-life-vlans.log qual-wan-cycle.log qual-lan-cycle.log qual-vlan-cycle.log; do
    sshg "cat /var/log/$f" >"$d/evidence/$f" 2>/dev/null || true
  done
}
up(){
  [[ $# == 4 ]]
  if owned && v dominfo "$id" >/dev/null 2>&1; then
    [[ $(v domuuid "$id") == "$(cat "$d/domain-uuid")" ]]
    ready
    return
  fi
  [[ ! -e "$d" ]]
  bash "$h" prepare "$@"
  bash "$h" upload
  bash "$h" start
  wait_for 360 ready
  stage "NATIVE_BOOTSTRAP_PASS"
}
test_cycle(){
  local cloud=$1
  owned && ready
  if [[ -f "$d/test.pass" ]]; then echo "Previously completed test for $id"; return; fi
  stage "Copy test drivers"
  sshg 'apk add --no-cache py3-pexpect >/dev/null'
  for f in guest-acceptance.sh firewall-install.py firewall-verify.py firewall-network.py guest-clients.sh guest-network-tests.sh guest-lifecycle.sh guest-collect.py; do
    sshg "cat >/root/$f" < "$root/$f"
  done
  sshg 'cat >/root/qual-client.qcow2' < "$cloud"
  sshg 'bash /root/guest-acceptance.sh health'
  stage "API lifecycle, autostart and host reboot"
  sshg 'bash /root/guest-lifecycle.sh create'
  sshg 'bash /root/guest-lifecycle.sh verify'
  sshg 'bash /root/guest-lifecycle.sh reboot'
  old=$(sshg 'cat /proc/sys/kernel/random/boot_id')
  sshg 'nohup sh -c "sleep 2; reboot" </dev/null >/dev/null 2>&1 &'
  rebooted(){ local boot; boot=$(sshg 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null) && [[ "$boot" != "$old" ]] && sshg 'bash /root/guest-lifecycle.sh verify' >/dev/null 2>&1; }
  wait_for 240 rebooted
  echo L1_REBOOT_PERSISTENCE_PASS
  sshg 'bash /root/guest-lifecycle.sh cleanup'
  stage "Real ISO installation"
  # The seed media is not necessarily mounted after reboot; reattach read-only.
  sshg 'mountpoint -q /mnt/litevmm-payload || mount -o ro /dev/sr0 /mnt/litevmm-payload'
  sshg 'bash /root/guest-acceptance.sh create'
  sshg 'bash /root/guest-acceptance.sh start'
  sleep 30
  sshg 'python3 /root/firewall-install.py; rc=$?; echo "$rc" >/var/log/litevmm-lab-firewall-install.exit; exit "$rc"'
  sshg 'bash /root/guest-acceptance.sh disk-boot'
  sleep 30
  sshg 'python3 /root/firewall-verify.py --configure'
  stage "Verify corrected ISO graceful restart"
  sshg 'curl -fsS -K /root/.litevmm-curl http://127.0.0.1:5186/api/vms/qual-firewall/restart -X POST -d timeout=45 | jq -e ".graceful==true and .restarted==true"'
  sleep 25
  sshg 'python3 /root/firewall-verify.py'
  stage "Network clients and VLAN"
  sshg 'bash /root/guest-clients.sh wan; bash /root/guest-clients.sh lan'
  sshg 'python3 /root/firewall-network.py'
  sshg 'for n in lan wan vlan; do bash /root/guest-network-tests.sh "$n"; done'
  sshg 'python3 /root/guest-collect.py cycle'
  touch "$d/test.pass"
}
case ${1:-} in
 up) shift; up "$@";;
 test) shift; test_cycle "$@";;
 down) if owned; then collect; bash "$h" down; fi;;
 run)
  shift; [[ $# == 4 ]]
  [[ ! -e "$d" ]] || { echo "Use a unique cycle ID (or up/test/down for an existing lab)"; exit 1; }
  finish(){ local rc=$?; trap - EXIT; set +e; if owned; then collect; bash "$h" down; cleanup=$?; [[ $cleanup == 0 ]] || rc=1; echo "$rc" >"$d/cycle.exit"; fi; exit "$rc"; }
  trap finish EXIT
  up "$@"
  test_cycle "$1"
  echo CYCLE_PASS
  ;;
 *) echo 'cycle.sh up CLOUD SOURCE REVISION ISO | test CLOUD | down | run CLOUD SOURCE REVISION ISO'; exit 2;;
esac
