#!/usr/bin/env bash
# Deliberate tunnel process failure ONLY inside the disposable lab source.
set -Eeuo pipefail
[[ -f /etc/litevmm-lab/source-revision && $(hostname) == litevmm-qual-02 ]]
peer=${1:?paired lab node ID required}
[[ $peer =~ ^[a-f0-9]{32}$ ]]
api(){ curl --max-time 10 -fsS -K /root/.litevmm-curl "http://127.0.0.1:5186/api$1" "${@:2}"; }
ready(){ api /replications/qual-firewall | jq -e --arg p "$peer" '.peer_id==$p and .running and (.disks|length>0 and all(.[]; .ready and .recoverable and .backplane_connected))' >/dev/null; }
ready
pf="/run/vmapi-backplane/$peer.websocat.pid"
old=$(cat "$pf")
[[ "$old" =~ ^[0-9]+$ && $(cat "/proc/$old/comm") == websocat ]]
kill -KILL "$old"
backplanectl show "$peer"
for i in $(seq 1 30); do
  new=$(cat "$pf" 2>/dev/null || true)
  if [[ "$new" =~ ^[0-9]+$ && "$new" != "$old" ]] && ready; then
    echo "TRANSPORT_RECONNECT_PASS old=$old new=$new"
    exit 0
  fi
  sleep 2
done
echo 'Reconnect did not complete before deadline' >&2
exit 1
