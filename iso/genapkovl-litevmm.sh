#!/bin/sh
set -eu
host=${1:-litevmm}
src=${LITEVMM_SOURCE:?}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
install -d "$tmp/opt/litevmm" "$tmp/usr/local/sbin" "$tmp/usr/local/bin" "$tmp/usr/local/share/litevmm" "$tmp/etc/local.d" "$tmp/etc/apk/protected_paths.d" "$tmp/etc/network" "$tmp/etc/runlevels/boot" "$tmp/etc/runlevels/default"
for path in VERSION install.sh bin lib cgi www etc openrc systemd lighttpd nginx pam docker tests; do
  [ ! -e "$src/$path" ] || cp -R "$src/$path" "$tmp/opt/litevmm/"
done
install -m 755 "$src/iso/setup-litevmm" "$tmp/usr/local/sbin/setup-litevmm"
install -m 755 "$src/iso/installer-console.sh" "$tmp/usr/local/sbin/litevmm-console"
install -m 644 "$src/iso/installed-inittab" "$tmp/usr/local/share/litevmm/installed-inittab"
sed -e 's|tty1::respawn:/sbin/getty 38400 tty1|tty1::respawn:/sbin/getty -n -l /usr/local/sbin/litevmm-console 38400 tty1|' \
    -e 's|ttyS0::respawn:/sbin/getty -L 115200 ttyS0 vt100|ttyS0::respawn:/sbin/getty -n -l /usr/local/sbin/litevmm-console -L 115200 ttyS0 vt100|' \
    "$src/iso/installed-inittab" > "$tmp/etc/inittab"
install -m 755 "$src/iso/firstboot.sh" "$tmp/usr/local/sbin/litevmm-firstboot"
install -m 755 "$src/iso/firstboot.start" "$tmp/etc/local.d/litevmm.start"
for tool in websocat wsvpn; do
  install -m 755 "$src/iso/payload/$tool" "$tmp/usr/local/bin/$tool"
  install -m 644 "$src/iso/payload/$tool.version" "$tmp/usr/local/share/litevmm/$tool.version"
done
. "$src/iso/packages.sh"
printf '%s\n' $LITEVMM_APKS > "$tmp/etc/apk/world"
cat > "$tmp/etc/network/interfaces" <<'NET'
auto lo
iface lo inet loopback
NET
printf 'LiteVMM installation media. Press Enter at the local installation console; no login required.\n' > "$tmp/etc/motd"
ln -s /etc/init.d/networking "$tmp/etc/runlevels/boot/networking"
ln -s /etc/init.d/local "$tmp/etc/runlevels/default/local"
ln -s /etc/init.d/acpid "$tmp/etc/runlevels/default/acpid"
{
  printf '+usr/local/sbin/setup-litevmm\n+usr/local/sbin/litevmm-firstboot\n+usr/local/bin/websocat\n+usr/local/bin/wsvpn\n+usr/local/share/litevmm/websocat.version\n+usr/local/share/litevmm/wsvpn.version\n'
  find "$tmp/opt/litevmm" -type f | sed "s#^$tmp/# +#" | sed 's/^ //'
} > "$tmp/etc/apk/protected_paths.d/litevmm.list"
chmod 755 "$tmp"
tar -C "$tmp" -c . | gzip -9n > "$host.apkovl.tar.gz"
