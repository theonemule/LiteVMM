# LiteVMM 1.0.0 qualification and support scope

1.0.0 promotes the validated 0.13.0 implementation. Target is trusted
single-administrator deployments; pairing grants substantial host control
and storage trust. Never pair with untrusted systems or expose administrative
HTTP, Docker, NFS, terminal or file-management endpoints to the internet.

## Compatibility and scope

| Environment | Evidence |
|---|---|
| Intel x86-64 Linux / libvirt L0, nested KVM | Real L1/L2, VMX and QMP KVM enabled |
| Alpine 3.22 native LiteVMM | Virtualization, backup-only, Docker, combined profiles |
| Official LiteFW 2.2.27 (Alpine 3.24) | Installed disk, DHCP/DNS/NAT/DNAT/VLAN/default-deny tests |
| Native kernel NFSv4.2 | Actual peer storage, VM backup/replica, Docker volume and OCI |
| Alpine 3.24 storage container / UNFS3 | Actual native-client NFSv3/WebSocket interop |
| Docker 28.3.3 overlay2 on Alpine | Local lifecycle, single- and multilayer remote image execution |
| Debian, ARM64, Windows/Hyper-V, other kernels/storage drivers | Not qualified by this lab |
| Physical-host HA or automatic fencing | Not demonstrated; two L1 nodes share L0 |

## Install and upgrade

Read README profile instructions and use a trusted, pinned source archive.
Back up VM configs/disks and verify a restoration before upgrades. Back up
/etc/vmapi and the entire configured VMAPI data roots, including peer trust
and TLS private keys, to encrypted restricted storage. Record installed
package and kernel versions, configured profiles, bridge definitions and
network reachability. Stop remote OCI consumers before changing rootfs export
or runtime code. Upgrade a disposable/staging node before a production node;
verify authenticated API, correct profile capabilities and peer TLS trust.
Backup-only is now an explicit API boundary even when tools remain installed.
Other profiles continue runtime discovery as documented.

Rollback: stop affected disposable/staging workloads gracefully, retain data,
reinstall the previously pinned source and restore matching configuration and
data backups. Do not blindly replace a running VM disk or restore duplicate
firewall identities; validate backups and networks before starting a restored
VM. No production networking changes are part of qualification.

## Qualification evidence and gate

Run tests/nested-lab/ci-qualify.sh on a trusted CI163 runner with exact cloud
image and appliance checksums, source SHA, artifact origin and artifact kind.
The runner requires two real clean native cycles and rejects missing input,
failed tests or resource collisions. Local-source-build is useful functional
qualification but does not satisfy official-appliance artifact provenance.
CI publishes logs and checksums. Manual dispatch and monthly runs on the
first calendar day are mandatory gates, with no hosted-runner substitution.
No pull_request workflow executes untrusted code on the self-hosted runner.

Verified through lab exercises: signed pair trust, HTTP negative tests,
trusted HTTPS and CA rotation, WSS NFS reads/writes, bounded container OOM,
input rejection, safe VM delete/restore, and failed overlay provisioning
rollback. Private key/tunnel credential files are root-only. Do not expose
secrets in artifacts. TLS security depends on platform-maintained packages;
the Alpine 3.22 lab uses OpenSSL 3.5 LTS. Apply supported distribution
security updates and upgrade before distribution support expires.

## Release qualification and limitations

The 0.13.0 integrated CI run 47650450635 passed all required gates using the
official 2.2.27 appliance. A separate fresh release-artifact deployment passed
11 network assertions before backup and restoration and 11 after restoration,
including live and cold backup checksums and complete teardown. The 1.0.0
release requires its own successful CI163 run. Interactive browser VNC,
other storage drivers/kernels, performance SLA, hardware-specific compatibility
and physical-node HA are not qualified. No automatic production deployment.
