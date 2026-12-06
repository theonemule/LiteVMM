#!/bin/sh
set -eu
umask 077
echo LITEVMM_BOOTSTRAP_BEGIN >/dev/ttyS0
exec >/var/log/litevmm-lab-bootstrap.log 2>&1
trap 'rc=$?; echo "$rc" >/var/lib/litevmm-lab-bootstrap.exit; echo "LITEVMM_BOOTSTRAP_EXIT=$rc" >/dev/ttyS0' EXIT
mkdir -p /root/.ssh /mnt/litevmm-payload /opt/litevmm-src
chmod 700 /root/.ssh
mount -o ro /dev/sr0 /mnt/litevmm-payload
cp /mnt/litevmm-payload/authorized_keys /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
apk add --no-cache openssh
ssh-keygen -A
# The cloud image may keep root locked or reject root in its default sshd.
# A separate key-only listener is scoped to the disposable L1 guest.
apk add --no-cache openssl
printf 'root:%s\n' "$(openssl rand -hex 32)" | chpasswd
cat >/etc/ssh/litevmm-lab-sshd.conf <<'CFG'
Port 2222
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AuthenticationMethods publickey
AuthorizedKeysFile .ssh/authorized_keys
CFG
/usr/sbin/sshd -t -f /etc/ssh/litevmm-lab-sshd.conf
cat >/etc/init.d/litevmm-lab-sshd <<'INIT'
#!/sbin/openrc-run
command=/usr/sbin/sshd
command_args="-D -f /etc/ssh/litevmm-lab-sshd.conf"
command_background=true
pidfile=/run/litevmm-lab-sshd.pid
depend() { need net; }
INIT
chmod 755 /etc/init.d/litevmm-lab-sshd
rc-update add litevmm-lab-sshd default
rc-service litevmm-lab-sshd start
modprobe kvm_intel
test -c /dev/kvm
grep -qw vmx /proc/cpuinfo
cd /mnt/litevmm-payload
sha256sum -c SHA256SUMS
tar -xf source.tar -C /opt/litevmm-src
mkdir -p /etc/litevmm-lab
cp source-revision /etc/litevmm-lab/source-revision
# Ephemeral credentials staged in private lab state, never stored in Git.
apk add --no-cache openssl
password=$(cat /mnt/litevmm-payload/api-password)
printf 'user = "lab:%s"\n' "$password" >/root/.litevmm-curl
chmod 600 /root/.litevmm-curl
cd /opt/litevmm-src
VMAPI_HTTP_USER=lab VMAPI_HTTP_PASSWORD="$password" ./install.sh --profile virtualization --port 5186 </dev/null
unset password
curl -fsS -K /root/.litevmm-curl http://127.0.0.1:5186/api/ >/var/lib/litevmm-lab-api.json
echo LITEVMM_NATIVE_READY
