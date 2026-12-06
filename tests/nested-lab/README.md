# Native nested KVM qualification lab

The L0 host uses existing libvirt system access. L1 is a transient Alpine cloud
image with CPU host passthrough and required VMX; L2 firewall and clients are
created only through the native LiteVMM REST API. L1 uses existing libvirt
default NAT for package retrieval; L2 bridges have no physical interfaces,
host IPv4 addresses or default route. This does not test a production network.

Prerequisites: authorized L0 libvirt access, Intel nested=Y, default storage
pool and NAT network, qemu-img, genisoimage, SSH, openssl, at least 9 GB free
RAM and 30 GB disk, trusted Alpine cloud image and firewall ISO. Do not reuse
an existing LAB_ID. Source archive must be from a pinned Git commit. Keep
state/ephemeral credentials private; never add them to Git.

Example (run from physical host, set paths to actual artifacts):

    export LAB_ID=litevmm-qual-03
    ./host.sh prepare "$CLOUD_IMAGE" "$SOURCE_ARCHIVE" "$SOURCE_SHA" "$FIREWALL_ISO"
    ./host.sh upload
    ./host.sh start
    ./host.sh status

Poll status until bootstrap exit 0, then:

    ./host.sh ssh 'cat >/root/guest-acceptance.sh' < guest-acceptance.sh
    ./host.sh ssh 'bash /root/guest-acceptance.sh health'
    ./host.sh ssh 'bash /root/guest-acceptance.sh create'
    ./host.sh ssh 'bash /root/guest-acceptance.sh start'
    ./host.sh ssh 'apk add --no-cache py3-pexpect'
    ./host.sh ssh 'cat >/root/firewall-install.py' < firewall-install.py
    ./host.sh ssh 'python3 /root/firewall-install.py; rc=$?; echo "$rc" >/var/log/litevmm-lab-firewall-install.exit; exit "$rc"'
    ./host.sh ssh 'bash /root/guest-acceptance.sh disk-boot'

After the installed firewall reaches its serial login, apply the explicit
lab-only forwarding rule once:

    ./host.sh ssh 'cat >/root/firewall-verify.py' < firewall-verify.py
    ./host.sh ssh 'python3 /root/firewall-verify.py --configure'

The installer selects only the fresh L2 /dev/vda. It maps WAN/LAN using
MACs from the LiteVMM API, configures isolated static addresses, generates
a random web credential locally and drives the actual serial prompts.
No production pfSense configuration is used. For clients, copy the trusted
cloud image into L1 and invoke guest-clients.sh wan and lan:

    ./host.sh ssh 'cat >/root/qual-client.qcow2' < "$CLOUD_IMAGE"
    ./host.sh ssh 'cat >/root/guest-clients.sh' < guest-clients.sh
    ./host.sh ssh 'bash /root/guest-clients.sh wan'
    ./host.sh ssh 'bash /root/guest-clients.sh lan'

The LAN client prints FIREWALL_ROUTING_PASS on its serial console if the WAN
HTTP payload traverses the firewall. Check QMP query-kvm for all guests and
firewall NAT counters. The client runner supports an optional retry argument
which replaces cloud-init and restarts an existing lab client.

Capture relevant L1 logs, serial and API evidence before teardown. Run
./host.sh down even after partial provisioning; it checks the lab ownership
marker and domain UUID and only deletes its dedicated volumes. Keep a unique
LAB_ID per cycle. Current staged runner uses separate commands because the
remote SSH broker has a short command timeout. End-to-end orchestration,
failure recovery and two fully unattended clean cycles remain acceptance work.

## Network and local backup acceptance

On a fresh installed lab firewall, after firewall-verify.py --configure:

    ./host.sh ssh 'cat >/root/firewall-network.py' < firewall-network.py
    ./host.sh ssh 'python3 /root/firewall-network.py'
    ./host.sh ssh 'cat >/root/guest-network-tests.sh' < guest-network-tests.sh
    ./host.sh ssh 'bash /root/guest-network-tests.sh lan'
    ./host.sh ssh 'bash /root/guest-network-tests.sh wan'
    ./host.sh ssh 'bash /root/guest-network-tests.sh vlan'

The scripts set only isolated synthetic subnets and create a VLAN 200 client
VM; the client configures an 802.1Q tagged NIC. Read each guest serial socket
and require a complete QUAL_RESULTS_BEGIN/END block with 11 total PASS lines
(three WAN, four LAN, four VLAN) and zero FAIL lines. The first configuration
script is intended to run once per clean firewall; client retries use the
optional retry argument for the existing VLAN guest.

Local backup tests use guest-backup-tests.sh. Run live, poll the API job ID
in /var/log/qual-live-job.json and save the completed job JSON as
/var/log/qual-live-result.json, then check-live. Run stop, cold, poll/save
/var/log/qual-cold-result.json, then check-cold and restore. The restore
explicitly replaces only the disposable qual-firewall identity. Verify the
restored firewall using firewall-verify.py (without --configure), and repeat
all three network client tests (vlan retry for the existing VLAN guest).

LiteFW 2.2.24 local ISO required enabling the existing acpid service in the
guest before graceful ACPI shutdown worked (LITEFW2 issue #2). Do not bypass
that failure by counting a forced stop as graceful shutdown. For testing the
remaining backup gates, the lab workaround is rc-update add acpid default
and rc-service acpid start on the disposable appliance only.

The second L1 peer can be provisioned with LAB_MEMORY_MIB=3072 and LAB_VCPUS=2.
The harness reserves additional host headroom and refuses a domain collision.

## Two-host replication acceptance

Provision a second transient L1 with the same source archive and a unique
LAB_ID=litevmm-qual-peer; wait for bootstrap exit 0. On the physical host:

    ./peer-pair.sh litevmm-qual-02 litevmm-qual-peer

This exchanges signed bundles through the two disposable nodes' APIs; the
temporary credential-containing files are deleted. Peer HTTP is used only
on the libvirt NAT lab network, not a production transport qualification.
Start replication with POST /api/replications (name=qual-firewall, peer_id
from the source state directory, speed=0). Require source status disks[0]
ready and recoverable, and the peer replica inventory recoverable and active.
Start a live backup with peer_id while mirroring; require completion and the
archive in the peer's backup inventory. Verify its contents and checksum.

For a non-destructive-to-production recovery proof, copy firewall-marker.py
into the L1 source and write the synthetic marker 'replicated' inside the
disposable L2 firewall. Require a ready mirror, then DELETE the replication
relationship (retains replica). Write 'after-mirror' on the source guest and
verify it. Gracefully shut down the source via API, POST
/api/replications/qual-firewall/restore with peer_id, then start the VM.
Check the restored marker is 'replicated', not 'after-mirror', using
firewall-marker.py check replicated. Verify the installed appliance and
rerun guest network tests. No duplicate firewall identity is booted on the
peer; this is disk recovery to the original host, not automatic HA failover.

### Abrupt tunnel failure and cross-host recovery

With a ready mirror on the disposable source, copy peer-reconnect.sh into
the source guest and run it with the paired lab node ID. It kills only the
verified source-side websocat process and polls for a different process and
ready/recoverable mirror. Write a new synthetic marker and confirm the guest
continues responding. Check the destination replica inventory independently.

For stopped migration, ensure the destination has qwan, qlan and qvlan
isolated bridges and no qual-firewall VM. Verify migration is rejected while
the source is running, stop replication (retain replica), and shut down the
source cleanly. POST /api/cluster/migrate with vm=qual-firewall and node_id.
Wait for a successful response before checking that the source inventory
no longer contains the firewall and the destination contains exactly one
stopped firewall. Check qcow2, start the destination, run firewall-verify.py
and firewall-marker.py, and use peer-client.sh to provision a destination
LAN client. Require PEER_LAN_DHCP_DNS_AUTH_PASS from its serial console.
Reverse the migration with the same stopped/absent/present assertions.

To test the earlier remote live backup independently, keep the returned
source stopped. On the peer restore the qual-peer-live archive through
/api/backups/restore, check the disk, boot, verify and rerun the peer client
test (retry). Then shut down and delete only the disposable recovered peer
copy before starting the original. There must never be two running firewall
instances with the same identity. This is manually coordinated migration and
recovery, not a claim of automatic HA/fencing.

The local 2.2.24 image also has a boot-order defect: litefwm-init may generate
the loopback-only HTTP bind before networking restores the LAN roles/IPs.
LITEFW2 #3 tracks this. Candidate source fix fa610de on the separate local
qualification/appliance-boot branch adds after networking and enables acpid.
The generated overlay and existing LAN security tests passed; equivalent
changes were applied to both disposable installed guests, then rebooted.
The LAN listener was regenerated correctly and the peer client passed.
A rebuilt ISO from the fixed source is still required.
