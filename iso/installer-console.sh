#!/bin/sh
# Only the local live console may launch the installer without authentication.
set -eu
if [ -e /etc/litevmm-installed ] || ! grep -q '^/media/.*/apks' /etc/apk/repositories; then
  exec /bin/login
fi
case "$(awk '$2=="/"{print $3;exit}' /proc/mounts)" in
  tmpfs|ramfs|rootfs|overlay) ;;
  *) exec /bin/login;;
esac
case "$(tty)" in
  /dev/tty1) chvt 1 2>/dev/null || :;;
  /dev/ttyS0) ;;
  *) exec /bin/login;;
esac
export TERM="${TERM:-linux}"
while :; do
  if [ -e /run/litevmm-install-complete ]; then
    printf '\nInstallation complete. Remove the USB drive and press Enter to shut down: '
    IFS= read -r answer || exit 0
    exec /sbin/poweroff
  fi
  printf '\nLiteVMM %s - installation console (no login required)\n' "$(cat /opt/litevmm/VERSION)"
  if [ -d /sys/firmware/efi ]; then printf 'Boot mode: UEFI\n'; else printf 'Boot mode: BIOS\n'; fi
  # Both local consoles may display the disk selection wizard immediately.
  # setup-litevmm acquires an exclusive lock before any confirmation or changes.
  if /usr/local/sbin/setup-litevmm; then
    continue
  fi
  printf '\nInstallation stopped. Press Enter to retry: '
  IFS= read -r answer || exit 0
done
