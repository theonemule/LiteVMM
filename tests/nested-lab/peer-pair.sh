#!/usr/bin/env bash
# Pair only the two disposable lab hosts. Keep signed bundles private.
set -Eeuo pipefail
umask 077
base=${LAB_STATE_ROOT:-$HOME/.local/state/litevmm-nested-lab}
a=${1:-litevmm-qual-02}
b=${2:-litevmm-qual-peer}
[[ $a =~ ^litevmm-qual-[a-z0-9-]+$ && $b =~ ^litevmm-qual-[a-z0-9-]+$ && $a != "$b" ]]
ip_for(){ virsh -c qemu:///system domifaddr "$1" --source lease | awk '$3=="ipv4"{sub(/\/.*/,"",$4);print $4;exit}'; }
for n in "$a" "$b"; do
 [[ $(cat "$base/$n/owner") == "$n" && $(virsh -c qemu:///system domuuid "$n") == "$(cat "$base/$n/domain-uuid")" ]]
done
ip_a=$(ip_for "$a"); ip_b=$(ip_for "$b")
[[ $ip_a == 192.168.122.* && $ip_b == 192.168.122.* ]]
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
api(){ local n=$1 ip=$2 path=$3; shift 3; curl -fsS --max-time 15 -K "$base/$n/api-curl" "http://$ip:5186/api$path" "$@"; }
api "$a" "$ip_a" /cluster/identity >"$tmp/a-id"
api "$b" "$ip_b" /cluster/identity >"$tmp/b-id"
id_a=$(jq -r .node_id "$tmp/a-id"); id_b=$(jq -r .node_id "$tmp/b-id")
[[ $id_a =~ ^[a-f0-9]{32}$ && $id_b =~ ^[a-f0-9]{32}$ && $id_a != "$id_b" ]]
api "$a" "$ip_a" /cluster/pair/request -X POST --data-urlencode "name=$a" --data-urlencode "endpoint=http://$ip_a:5186" >"$tmp/request"
api "$b" "$ip_b" /cluster/pair/accept -X POST --data-urlencode "bundle@$tmp/request" --data-urlencode "name=$b" --data-urlencode "endpoint=http://$ip_b:5186" >"$tmp/response"
api "$a" "$ip_a" /cluster/pair/complete -X POST --data-urlencode "bundle@$tmp/response" | jq -e '.trusted==true'
api "$a" "$ip_a" /cluster/peers | jq -e --arg id "$id_b" 'any(.[]; .node_id==$id)'
api "$b" "$ip_b" /cluster/peers | jq -e --arg id "$id_a" 'any(.[]; .node_id==$id)'
printf '%s\n' "$id_b" >"$base/$a/peer-id"
printf '%s\n' "$id_a" >"$base/$b/peer-id"
echo PEER_PAIRING_PASS
