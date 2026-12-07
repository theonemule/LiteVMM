#!/usr/bin/env bash
# Use the runner's existing Docker access for a least-privilege KVM test harness.
# The installed appliance is a native QEMU/KVM guest, not a container.
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
[[ $# == 2 && -f "$1" && -f "$2" ]] || { echo "Usage: $0 dist/installer.iso" >&2; exit 2; }
iso=$(realpath "$1")
usb=$(realpath "$2")
[[ "$iso" == "$root"/dist/* && "$usb" == "$root"/dist/* ]] || { echo "ISO must be under dist/" >&2; exit 2; }
test -c /dev/kvm
mkdir -p dist/appliance-test
tag="litevmm-iso-qa:${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-$$"
cleanup(){ docker image rm "$tag" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker build --tag "$tag" - <<'DOCKER'
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends qemu-system-x86 qemu-utils python3 python3-pexpect ovmf ca-certificates xorriso mtools && rm -rf /var/lib/apt/lists/*
DOCKER
docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
  --device /dev/kvm --group-add "$(stat -c %g /dev/kvm)" --user "$(id -u):$(id -g)" \
  --mount "type=bind,src=$root,dst=/src,readonly" \
  --mount "type=bind,src=$root/dist/appliance-test,dst=/src/dist/appliance-test" \
  --workdir /src "$tag" bash -ec 'python3 tests/verify-iso-uefi.py "$1"; python3 tests/appliance-install.py "$1" bios; python3 tests/appliance-install.py "$1" uefi-usb; python3 tests/appliance-install.py "$2" uefi-fat32' -- "/src/${iso#"$root"/}" "/src/${usb#"$root"/}"
