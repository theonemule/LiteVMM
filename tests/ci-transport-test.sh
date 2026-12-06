#!/usr/bin/env bash
# Run the real WebSocket + Lighttpd auth regression in a disposable fixture.
# No host filesystem mounts, devices or sudo; missing dependencies fail CI.
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
log=$(mktemp)
trap 'rm -f "$log"' EXIT
tar -C "$ROOT" -cf - bin lib tests/websocket-transport-test.sh | docker run --rm -i \
  --security-opt no-new-privileges alpine:3.24 sh -ec '
    apk add --no-cache -q bash coreutils grep sed gawk findutils jq curl openssl python3 socat iproute2 util-linux procps websocat lighttpd lighttpd-mod_auth >/dev/null
    mkdir /fixture; tar -xf - -C /fixture
    exec bash /fixture/tests/websocket-transport-test.sh
  ' | tee "$log"
if grep -q 'SKIP' "$log" || ! grep -Fxq 'websocket transports: PASS' "$log"; then
  echo 'Required WebSocket/Lighttpd transport regression did not complete' >&2
  exit 1
fi
