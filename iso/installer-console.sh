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
case "$(tty)" in /dev/tty1|/dev/ttyS0) ;; *) exec /bin/login;; esac
export TERM="${TERM:-linux}"
while :; do
  printf '\nLiteVMM %s - installation console\n' "$(cat /opt/litevmm/VERSION)"
  if [ -d /sys/firmware/efi ]; then printf 'Boot mode: UEFI\n'; else printf 'Boot mode: BIOS\n'; fi
  printf 'Press Enter to begin installation (no login required): '
  IFS= read -r answer || exit 0
  [ -z "$answer" ] || continue
  if ! mkdir /run/litevmm-installer.lock 2>/dev/null; then
    printf '\nInstallation is active on another console.\n'
    continue
  fi
  trap 'rmdir /run/litevmm-installer.lock 2>/dev/null || :' EXIT
  trap 'exit 1' HUP INT TERM
  if /usr/local/sbin/setup-litevmm; then
    printf '\nInstallation complete. Remove the USB drive and press Enter to shut down: '
    IFS= read -r answer || exit 0
    /sbin/poweroff
    exit 0
  fi
  rmdir /run/litevmm-installer.lock
  trap - EXIT HUP INT TERM
  printf '\nInstallation stopped. You may retry.\n'
done
