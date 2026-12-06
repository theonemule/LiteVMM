#!/usr/bin/env bash
# Purpose: verify Overview admin tools preserve local/remote host scope.
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf -- "$T"' EXIT
mkdir -p "$T/bin"

grep -Fq "hostRouteHash('admin',state.remotePeerId)" "$ROOT/www/app.js"
grep -Fq "peerWebUrl(session.url,state.remotePeerId)" "$ROOT/www/app.js"
grep -Fq "peerWebSocketUrl(session.path,state.remotePeerId)" "$ROOT/www/app.js"
grep -Fq "streamTarget('/files/archive')" "$ROOT/www/files.js"
grep -Fq '/api/cluster/peers/${encodeURIComponent(peer)}/proxy?path=' "$ROOT/www/files.js"
grep -Fq '/api/cluster/peers/${encodeURIComponent(peer)}/proxy?path=' "$ROOT/www/console.js"
grep -Fq 'id="fileBrowserHost"' "$ROOT/www/files.html"
grep -Fq 'host/terminal(?:/|$)|console/ws(?:/|$)' "$ROOT/lighttpd/vmapi.conf"

cat > "$T/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
[[ ${1:-} == -n ]] && shift
exec "$@"
MOCK
chmod +x "$T/bin/sudo"

cat > "$T/bin/peerctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ ${1:-} == proxy ]] || exit 2
[[ ${2:-} == aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ]]
[[ ${3:-} == POST ]]
[[ ${4:-} == /files/archive ]]
cat > "$VMAPI_TEST_BODY"
printf '\x50\x4b\x03\x04\x00\xff\xfe\x0a'
MOCK
chmod +x "$T/bin/peerctl"

body='path_0=%2Ftmp%2Fsample.bin'
printf '%s' "$body" | env \
  PATH="$T/bin:$PATH" VMAPI_LIB="$ROOT/lib/common.sh" PEERCTL="$T/bin/peerctl" \
  VMAPI_TEST_BODY="$T/body" REQUEST_METHOD=POST \
  PATH_INFO=/cluster/peers/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/stream \
  QUERY_STRING='path=%2Ffiles%2Farchive' \
  CONTENT_TYPE=application/x-www-form-urlencoded CONTENT_LENGTH=${#body} \
  bash "$ROOT/cgi/api.cgi" > "$T/response"

[[ $(cat "$T/body") == "$body" ]]
python3 - "$T/response" <<'PY'
from pathlib import Path
import sys
raw=Path(sys.argv[1]).read_bytes()
head, payload=raw.split(b"\r\n\r\n",1)
assert b"Status: 200 OK" in head
assert b"Content-Type: application/zip" in head
assert payload == b"\x50\x4b\x03\x04\x00\xff\xfe\x0a", payload
PY

echo 'remote admin tools: PASS'
