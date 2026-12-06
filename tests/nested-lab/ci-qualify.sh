#!/usr/bin/env bash
# Strict production-qualification entrypoint for a trusted CI163 runner.
set -Eeuo pipefail
umask 077
root=$(cd "$(dirname "$0")/../.." && pwd)
: "${LITEVMM_CLOUD_IMAGE:?configure pinned cloud image path}"
: "${LITEVMM_CLOUD_SHA256:?configure cloud checksum}"
: "${LITEVMM_FIREWALL_ISO:?configure pinned firewall ISO path}"
: "${LITEVMM_FIREWALL_SHA256:?configure firewall checksum}"
: "${LITEVMM_FIREWALL_REVISION:?configure firewall source SHA}"
: "${LITEVMM_FIREWALL_PROVENANCE:?configure official artifact URL}"
[[ $LITEVMM_CLOUD_SHA256 =~ ^[a-f0-9]{64}$ && $LITEVMM_FIREWALL_SHA256 =~ ^[a-f0-9]{64}$ && $LITEVMM_FIREWALL_REVISION =~ ^[a-f0-9]{40}$ ]]
[[ $LITEVMM_FIREWALL_PROVENANCE == https://github.com/theonemule/LITEFW2/* ]]
kind=${LITEVMM_FIREWALL_ARTIFACT_KIND:-official-artifact}
[[ $kind == official-artifact || $kind == local-source-build ]]
for tool in virsh qemu-img genisoimage jq curl openssl ssh ssh-keygen flock; do command -v "$tool" >/dev/null; done
rev=$(git -C "$root" rev-parse HEAD)
out="$root/dist/nested-evidence"; mkdir -p "$out"
printf '%s\n' "$rev" >"$out/litevmm-revision"
printf '%s\n' "$LITEVMM_FIREWALL_REVISION" >"$out/firewall-revision"
printf '%s\n' "$LITEVMM_FIREWALL_PROVENANCE" >"$out/firewall-provenance"
printf '%s\n' "$kind" >"$out/firewall-artifact-kind"
printf '%s  %s\n' "$LITEVMM_CLOUD_SHA256" "$LITEVMM_CLOUD_IMAGE" "$LITEVMM_FIREWALL_SHA256" "$LITEVMM_FIREWALL_ISO" | sha256sum -c | tee "$out/input-checksums.log"
state="${HOME}/.local/state/litevmm-ci-qualification"; mkdir -p "$state"; exec 8>"$state/lock"; flock -n 8
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git -C "$root" archive "$rev" >"$tmp/source.tar"
run="${GITHUB_RUN_ID:-$(date +%s)}-${GITHUB_RUN_ATTEMPT:-1}"
[[ $run =~ ^[0-9]+-[0-9]+$ ]]
virsh -c qemu:///system list --name | sort >"$out/original-running-vms"
for n in 1 2; do
  export LAB_ID="litevmm-qual-ci-$run-$n" LAB_MGMT_OCTET=$((235+n)) LAB_MEMORY_MIB=5120 LAB_STATE_ROOT="$state"
  rc=0
  bash "$root/tests/nested-lab/cycle.sh" run "$LITEVMM_CLOUD_IMAGE" "$tmp/source.tar" "$rev" "$LITEVMM_FIREWALL_ISO" 2>&1 | tee "$out/cycle-$n.log" || rc=$?
  if [[ -d "$state/$LAB_ID/evidence" ]]; then cp -r "$state/$LAB_ID/evidence" "$out/cycle-$n-evidence"; fi
  [[ $rc == 0 && $(cat "$state/$LAB_ID/cycle.exit") == 0 ]]
  grep -Fxq CYCLE_PASS "$out/cycle-$n.log"
  grep -Fxq 'NETWORK_11_OF_11_PASS cycle' "$out/cycle-$n.log"
  if grep -Eq '(^FAIL |^SKIP)' "$out/cycle-$n.log"; then exit 1; fi
  echo "cycle-$n PASS" >>"$out/gates"
done
virsh -c qemu:///system list --name | sort >"$out/final-running-vms"
cmp "$out/original-running-vms" "$out/final-running-vms"
(cd "$out"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum >SHA256SUMS)
echo 'NESTED_QUALIFICATION_PASS: 2 cycles, 22 network assertions, 0 required skips'
if [[ "$kind" != official-artifact ]]; then
  echo 'Release artifact qualification remains pending: locally built, CI-validated source.'
fi
