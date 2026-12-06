#!/bin/sh
set -eu
[ -f /etc/litevmm-installed ] || exit 0
[ "$(cat /etc/litevmm-installed)" = pending ] || exit 0
# Never initialize a live boot; only initialize the newly installed system.
case "$(awk '$2=="/"{print $3;exit}' /proc/mounts)" in ext2|ext3|ext4|xfs|btrfs) ;; *) echo 'Not an installed system' >&2; exit 1;; esac
umask 077
case "$(grep -m1 '^vendor_id' /proc/cpuinfo)" in
  *GenuineIntel*) module=kvm_intel;;
  *AuthenticAMD*) module=kvm_amd;;
  *) echo 'Unsupported CPU vendor for hardware KVM' >&2; exit 1;;
esac
modprobe "$module"
test -c /dev/kvm
grep -qxF "$module" /etc/modules || printf '%s\n' "$module" >> /etc/modules
# Installation is fully offline; all required APKs and pinned transports are already installed.
VMAPI_INSTALL_OFFLINE=1 /opt/litevmm/install.sh --profile virtualization </dev/null
# Check actual authenticated service readiness indirectly; credentials are stored hashed only.
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5186/api/system)
[ "$code" = 401 ] || { echo "Expected authenticated API, got $code" >&2; exit 1; }
printf 'complete\n' > /etc/litevmm-installed
# Replace temporary media repository paths with supported upstream repositories for future upgrades.
version=$(cut -d. -f1,2 /etc/alpine-release)
printf 'https://dl-cdn.alpinelinux.org/alpine/v%s/main\nhttps://dl-cdn.alpinelinux.org/alpine/v%s/community\n' "$version" "$version" > /etc/apk/repositories
printf 'LiteVMM installed. Management: port 5186; use a trusted management LAN.\n' > /etc/motd
echo 'LITEVMM FIRSTBOOT COMPLETE'
