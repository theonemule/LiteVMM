# LiteVMM 1.0.2

> **Documentation** lives in its own repository,
> [theonemule/LiteVMM-Docs](https://github.com/theonemule/LiteVMM-Docs): the
> [user guide](https://github.com/theonemule/LiteVMM-Docs/blob/main/user-guide/README.md) (console, page by page), the
> [API reference](https://github.com/theonemule/LiteVMM-Docs/blob/main/api/README.md), and the
> [technical guide](https://github.com/theonemule/LiteVMM-Docs/blob/main/technical/README.md) (daemons, peering, storage
> backplane, overlays, replication, security assumptions).

LiteVMM is a deliberately minimalist infrastructure API and console with selectable backup-only, VM + backup, Docker + backup, or VM + Docker + backup profiles. It is built from Bash, the Linux filesystem, native virtualization/container CLIs, fcgiwrap, and a small HTTP server. Debian uses systemd/Nginx, while Alpine uses OpenRC/lighttpd. LiteVMM includes a static Bootstrap console with no Node, PHP, application server, or front-end build runtime. Peer storage uses NFS carried through the existing LiteVMM WebSocket endpoint. Native LiteVMM installs on a VM or physical host use the Linux kernel NFSv4 stack for every workload profile; only the unprivileged LiteVMM storage container image uses a userspace NFSv3 server.

There is no application database, no libvirt dependency, no Python/Node backend, no custom userspace filesystem, and no container-management framework. The intent is a small, inspectable hypervisor: QEMU/KVM configuration and virtual disks are filesystem-backed and kept in separate roots, while Docker remains authoritative for its own objects. The existing `vmapi` name remains for the core command and filesystem layout. LiteVMM 0.10 intentionally removes the retired custom-filesystem, per-volume share, backup-upload, and per-disk replication transport interfaces.

## Bare-metal x86-64 installation

The native appliance ISO is the primary release artifact. See [ISO installation
and build instructions](iso/README.md). GitHub Actions builds and tests the ISO
on the self-hosted ci163-litevmm runner before publishing a release.

The optional storage companion is available from GitHub Container Registry:
`docker pull ghcr.io/theonemule/litevmm-storage:1.0.0`.

## Install on existing x86-64 Linux hardware

Use a native supported Linux installation (Alpine or Debian family) with
hardware virtualization enabled in firmware. Before installing, verify:

```bash
uname -m
grep -E 'vmx|svm' /proc/cpuinfo
test -c /dev/kvm
```

The architecture should be x86_64 and the KVM device must be available.
Use an up-to-date supported Linux kernel and distribution.

Download the source archive and SHA256SUMS from the matching GitHub release.
Verify the source archive checksum, extract it, enter the extracted directory,
and run:

```bash
sudo ./install.sh --profile virtualization --port 5186
```

Use a separate management interface and isolated test bridges for guest WAN
and LAN. Do not bridge both firewall sides onto the same physical network or
replace the existing router until guest operation and recovery are verified.
Keep a local console available, use trusted HTTPS or an SSH tunnel for
management, and verify Linux driver support for each Ethernet adapter.
Specific hardware, firmware and power recovery behavior require local testing.

## Architecture

```text
Browser / curl
      |
 Bootstrap SPA
      |
   nginx/lighttpd
      |
   fcgiwrap
      |
  Bash CGI route
      |
      +----------------------+----------------------+
      |                      |                      |
    vmctl                 dockerctl            image/network tools
      |                      |                      |
  QEMU / KVM            Docker daemon         qemu-img / Docke
```

The network tools also manage named WSVPN TAP Layer-2 overlays. On Alpine, Lighttpd terminates HTTP(S), authenticates the peer, and proxies `/overlay/NAME` as plaintext WebSocket to a WSVPN listener bound only to loopback, so no additional public port is required.

The CGI layer does not reimplement lifecycle logic. It invokes the same shell APIs that can be used directly over SSH.


## Bootstrap web console

VMAPI includes a static single-page console at the HTTP root:

```text
http://127.0.0.1:5186/
```

The console covers:

- overview/status counts for VMs, containers, VM images and Docker images
- VM creation, start, stop, reboot, deletion and basic hardware editing
- VM disks, NICs and PCI passthrough entries
- optional cloud-init NoCloud provisioning with pasted user-data and per-VM seed ISOs
- VNC/serial/QMP console information
- VM ISO/disk-image upload, listing and deletion
- Docker container creation, lifecycle, inspection and resource/restart updates
- Docker image pull/list/remove plus streamed build-context image builds
- federated Docker image discovery plus zero-copy peer-backed container root filesystems, with explicit local pulls and an optional OCI registry
- Docker network create/list/inspect/remove plus host bridge/interface visibility
- named WSVPN TAP-over-WebSocket Layer-2 overlays for paired peers
- continuous VM disk replication to paired storage-backplane nodes without requiring an overlay network
- Docker volume create/list/inspect/remove with Docker-local, host bind, NFS, SMB/CIFS, tmpfs, custom-driver, and LiteVMM peer-backed NFS/WSS storage
- five-second host, VM and container resource monitoring with rolling in-browser graphs
- a System information view with OS, kernel, CPU/RAM, IP addressing, routes, disks, mounts, service state, and installed component versions

The UI is plain HTML, CSS and JavaScript using a vendored Bootstrap 5 bundle. It does not require Internet access and there is no npm or front-end build step on the host.

### Authentication behavio

Both `/` and `/api/` are protected by the same HTTP Basic configuration. Debian installations use Nginx with PAM-backed local users. Alpine installations use lighttpd with an htpasswd file generated by `install.sh` from `VMAPI_HTTP_USER` and `VMAPI_HTTP_PASSWORD` when supplied, or by an interactive prompt. Visiting the console causes the browser's normal HTTP Basic login challenge. Once authenticated, the browser automatically reuses those same credentials for same-origin API calls. The JavaScript does **not** receive, store, or persist the user's password.

Because HTTP Basic credentials are only encoded, not encrypted, keep the default loopback-only listener and use an SSH tunnel during testing, or configure TLS before exposing the service to a LAN.

## Remote API regression test

Run the black-box regression suite from any Linux machine with `bash`, `curl`, and `python3`. It authenticates exactly like the portal, exercises the public HTTP API, validates every response, creates uniquely named VMAPI/Docker/Compose/file fixtures, and removes them when it exits.

```bash
./tests/api-regression-curl.sh http://10.0.4.62:5186 alice
```

On an installed VMAPI host, the same non-root command is available globally:

```bash
vmapi-api-regression http://10.0.4.62:5186 alice
```

The script prompts for the portal password without echoing it. For CI, provide it through `VMAPI_PASSWORD`:

```bash
VMAPI_PASSWORD='...' ./tests/api-regression-curl.sh https://vmapi.example alice
```

Use `--insecure` only for a test server with a self-signed TLS certificate. A successful run ends with `authenticated HTTP regression checks completed and all test resources were removed`.

The default tier avoids host-network changes. On a disposable development host, add `--destructive` to also create, inspect, update, and remove a temporary Linux bridge and paired WSVPN overlay. That tier is recoverable through the same cleanup trap, but it has a wider blast radius and therefore requires an explicit opt-in.

To verify the actual Layer-2 data path between an already-paired hub and spoke,
run the two-host test from any Linux machine. It creates matching overlays and
temporary fixed-address endpoints through each host's authenticated HTTP API,
verifies the TAP device and bridge attachment on both sides, then proves a
DHCP lease, ARP broadcast resolution, and ICMP through WSVPN TAP over WebSocket
before removing every test resource.

```bash
HUB_PASSWORD='...' SPOKE_PASSWORD='...' \
  ./tests/overlay-pair-curl.sh \
  http://hub.example:5186 hub-user \
  http://spoke.example:5186 spoke-use
```

The installed command is `vmapi-overlay-pair-test` and accepts the same fou
arguments. Omit either password environment variable to receive a hidden
interactive prompt.

To validate backup scheduling plus a real archive transfer over the signed
peer API, run:

```bash
SOURCE_PASSWORD='...' DESTINATION_PASSWORD='...' \
  vmapi-backup-pair-test \
  http://source.example:5186 source-user \
  http://destination.example:5186 destination-use
```

The test creates a disposable stopped VM, confirms that a peer-targeted backup
schedule retains the peer identity, streams a backup to the destination,
verifies that no staging copy remains on the source, downloads and inspects the
destination archive, and removes all test resources.

## QEMU/KVM storage model

VM configuration, VM disks, and ISO media use distinct storage roots. Each VM gets its own disk directory; backups and migrations assemble the configuration plus every attached disk into one portable archive.

The legacy layout below is still recognized for existing VMs; new VMs use the split layout described immediately after it.

```text
/var/lib/vmapi/
├── vms/
│   ├── debian01/
│   │   ├── vm.conf
│   │   ├── disk0.qcow2
│   │   ├── disk1.qcow2
│   │   ├── nvram.fd          # only for UEFI VMs
│   │   └── runtime/
│   │       ├── qemu.pid
│   │       ├── qmp.sock
│   │       └── serial.sock
│   └── ...
└── images/
    ├── debian.iso
    └── other shared install media
```

New installations use `/var/lib/vmapi/vms/NAME` for `vm.conf`, NVRAM, and runtime state; `/var/lib/vmapi/disks/NAME` for all attached disks; and `/var/lib/vmapi/isos` for shared read-only installation media. `vm.conf` is plain key/value metadata. The shell tools read it and construct the QEMU command at start time. Existing disk files beside `vm.conf` remain readable and are moved into the disk root during archive import.

Docker objects are **not** duplicated into this filesystem. The Docker daemon remains the inventory and state authority for containers, Docker images, Docker networks and Docker volumes.

### Brokered overlay networks

Creating a WSVPN TAP overlay from one LiteVMM host is a coordinated peer operation. Select one or more paired hosts in the network dialog and LiteVMM creates the local endpoint plus the matching endpoint on each selected peer through the authenticated peer API. A local hub creates remote spokes; a local spoke creates the selected remote host as its hub. Both ends use the same overlay name and bridge name, and the data plane runs as TAP Ethernet over the existing HTTP(S) WebSocket endpoint.

If either side cannot create or start its endpoint, LiteVMM rolls back the endpoints already created for that request. Deleting the overlay from the initiating host also deletes its paired endpoints.

### Trusted peer hosts

Pairing is a manual, three-step public-key exchange. Once two nodes are paired, the peer relationship is the trust boundary for control-plane calls and WebSocket backplane connections. Pair records remain root-only under `/var/lib/vmapi/peers`, and revoking a peer removes its HTTP credential, closes its overlay connections, and tears down its local storage-backplane mount.

### Shared peer storage backplane

Native LiteVMM installs on a VM or physical host run NFSv4.1/4.2 over TCP only, regardless of whether the selected workload profile is backup, virtualization, docker, or virtualization-docker. LiteVMM starts `rpc.nfsd` explicitly on `127.0.0.1:2049`, disables the distribution-managed NFS service, exports only `/var/lib/vmapi/backplane`, and verifies the actual listener before reporting the backplane healthy. The containerized storage node instead uses UNFS3 on an unprivileged loopback-only port and advertises NFSv3 to peers. In both cases NFS stays behind the LiteVMM WebSocket transport and is not published on the LAN/WAN.

The storage byte stream is carried through the existing LiteVMM HTTP(S) endpoint:

```text
feature / Docker / QEMU
        |
        v
peer NFS mount
        |
127.0.0.1:dynamic-port
        |
    websocat
        |
 WSS /backplane/storage
        |
 existing LiteVMM HTTP(S) port
        |  TLS terminates at Nginx/Lighttpd
        v
 plaintext WS on loopback
        |
    websocat
        |
127.0.0.1:2049
        |
   NFS server
        |
/var/lib/vmapi/backplane
```

The client runs `websocat` as a loopback TCP-to-WebSocket bridge and mounts it with the normal Linux NFS client. The storage host runs `websocat` as the matching plaintext WebSocket-to-TCP bridge on loopback. Nginx or Lighttpd owns the public HTTP(S) endpoint, TLS termination, and peer authentication before proxying the upgraded connection to `websocat`. One peer-wide mount is reused by backups, VM replicas, Docker volumes, read-only Docker image-rootfs exports, registry data, and future filesystem-backed storage features.

Each source node receives a namespace under `peers/NODE_ID/` with storage classes including `backups`, `replicas`, `docker-volumes`, `registry`, and `artifacts`. Shared read-only resources such as ISO media and Docker image-rootfs exports live under the backplane `shared/` tree.

### VM backups

Peer-targeted VM backups are created locally, then copied into the paired host's `backups/` namespace through the mounted backplane. The local staging archive is removed only after the filesystem copy succeeds. Local backups continue to use `/var/lib/vmapi/backups`. Backup-profile nodes inventory and serve the archives already present in their backplane tree; there is no separate peer-upload transport.

### Live VM disk replication

Virtualization profiles continuously mirror running VM disks directly into qcow2 files under the peer's `replicas/` namespace. QEMU `drive-mirror` performs the initial full synchronization and remains active for subsequent guest writes.

There is no replication-specific block receiver, per-disk WebSocket endpoint, or dedicated replication listener. QEMU writes to an ordinary path on the mounted NFS backplane. Stopping replication cancels the source mirror but retains the last synchronized qcow2 file until it is explicitly purged.

This is disk replication, not lock-step VM fault tolerance. LiteVMM does not replicate guest RAM or CPU state, perform distributed fencing, or automatically boot the destination VM after source failure.

### Peer-backed Docker volumes and zero-copy image rootfs

A Docker-capable host allocates a directory under the peer's `docker-volumes/` namespace and exposes it to Docker as an ordinary bind-backed named volume. Docker never talks to NFS directly and LiteVMM does not implement a custom filesystem or Docker volume plugin.

Docker images use a different model. LiteVMM does **not** replicate image archives and does not share or symlink Docker's mutable data root. The Docker daemon that pulled or built an image remains the only owner of those image layers. `docker-federationctl` combines local image metadata with the `/docker/images` inventory of directly paired hosts so every LiteVMM host can present one logical image catalog while the physical layers stay where they were created.

When a container on Host B uses an image that exists only on Host A, Host B asks Host A to expose an immutable merged root filesystem for that image under `shared/docker-rootfs/IMAGE_ID/rootfs`. On legacy `overlay2` stores, LiteVMM creates a read-only overlay mount over Docker's existing image layers. On Docker's containerd image store, LiteVMM asks the embedded containerd daemon to mount the image. That mounted rootfs crosses the existing NFS/WSS peer backplane. No `docker save`, tar archive, `docker load`, or layer replication is performed.

Host B creates only a tiny metadata stub image so Docker has the image configuration it needs for container creation. The `litevmm-remote` OCI runtime then uses the peer rootfs as the OverlayFS lower layer and creates the container's writable upper/work layers locally under `/var/lib/vmapi/remote-container-layers`. Unchanged files continue to come from Host A. Files written or copy-on-written by the container consume storage only on Host B.

This deliberately has remote-storage semantics. A peer-backed container requires the source host and its backplane path to be available when the container starts, and later reads of untouched lower-layer files still depend on that path. LiteVMM refreshes the source rootfs export when a peer-backed container starts; it does not poll or proactively copy images. If the same tag points to different image IDs on different peers, LiteVMM reports a conflict instead of selecting one silently.

An explicit `docker pull IMAGE` still means “store this image in the local Docker daemon.” Use it when a full local copy is desired. Normal peer-backed execution is selected by LiteVMM container creation and by the `/usr/local/bin/docker run|create` federation shim.

### Cloud-init provisioning

Virtualization profiles install `xorriso` and can attach a cloud-init NoCloud seed to any stopped VM. In the Create VM dialog, enable **Cloud-init provisioning**, optionally set the guest hostname, and paste user-data. LiteVMM accepts normal `#cloud-config` YAML or a cloud-init shell script beginning with a shebang. The guest image must already contain cloud-init with the NoCloud datasource enabled; LiteVMM does not install cloud-init inside the guest.

For a VM named `web01`, LiteVMM stores the generated material under `/var/lib/vmapi/vms/web01/cloud-init/` as `user-data`, `meta-data`, and `seed.iso`. The ISO is ISO9660 with volume label `cidata` and is attached to QEMU as read-only CD-ROM media. Because the seed lives in the VM configuration directory, ordinary LiteVMM backup, restore, and migration archives include it automatically.

Cloud-init determines first boot partly from its datasource instance ID. LiteVMM therefore generates a new NoCloud `instance-id` whenever the hostname or user-data is changed, causing normal per-instance cloud-init processing on the next boot. Saving an unchanged VM does not regenerate the seed. Disable cloud-init from the VM editor to remove the seed entirely.

The shell API reads user-data from standard input:

```bash
cat user-data.yaml | vm-cloud-init-set web01 --hostname web01
vm-cloud-init-show web01
vm-cloud-init-disable web01
```

The equivalent browser/API resource is `/api/vms/{name}/cloud-init`.

### Host file browse

The Overview page opens the file browser in a separate tab. It provides a
directory tree and file list with multi-file upload, ZIP download, directory
creation, move, and recursive delete. Every operation uses the same HTTP
authentication as the portal; no root shell or local test execution is
required. The API routes are `GET /api/files`, `PUT /api/files/content`,
`GET /api/files/content`, `POST /api/files/directories`,
`PATCH /api/files/move`, `POST /api/files/archive`, and `DELETE /api/files`.
The default browsing root is `/`; deployments can set `VMAPI_FILE_ROOT` fo
`filectl` to constrain it to a subtree. Deleting or moving the configured root
itself is always rejected.

### Docker Compose projects

The Compose view accepts pasted YAML or uploaded `.yaml`/`.yml` files. VMAPI validates a project with `docker compose config`, stores it at `/var/lib/vmapi/compose/PROJECT/compose.yaml`, and deploys it with `docker compose -p PROJECT up -d --remove-orphans`. Projects can be reviewed, deployed again, stopped with `down`, or deleted from the UI. Compose files can define the full Docker Compose surface, including images, networks, volumes, ports, environment values, and bind mounts, so only trusted administrators should deploy them.

## Installation profiles

The LiteVMM API and console are always installed. Choose exactly one workload profile:

- `backup` installs backup storage only. It hosts the loopback-only NFS/WSS backplane for backups, retained VM replicas, Docker volumes, read-only image-rootfs exports, and other peer storage.
- `virtualization` installs VM + backup. It includes QEMU/KVM, VM networking and consoles, cloud-init, overlays, VM backup creation, live disk replication, and the backup storage backplane.
- `docker` installs Docker + backup. It includes Docker/Compose management, container terminals, peer volumes, federated image discovery, zero-copy peer-backed image rootfs execution, the optional OCI registry, and the backup storage backplane.
- `virtualization-docker` installs VM + Docker + backup, combining the complete virtualization and Docker feature sets with the backup storage backplane.

On Alpine, Debian, Ubuntu, or a Debian derivative:

```bash
sudo ./install.sh --profile backup --port 5186
sudo ./install.sh --profile virtualization --port 5186
sudo ./install.sh --profile docker --port 5186
sudo ./install.sh --profile virtualization-docker --port 5186
```

Running `sudo ./install.sh` interactively presents the four profile choices and uses port `5186` by default. Noninteractive automation can set `VMAPI_INSTALL_PROFILE`, `VMAPI_HTTP_PORT`, `VMAPI_HTTP_USER`, and `VMAPI_HTTP_PASSWORD`.

Debian uses Nginx on `127.0.0.1:5186` by default. Alpine uses Lighttpd on the configured management port. Both web servers proxy `/backplane/storage` to a loopback-only plaintext `websocat` WebSocket listener; the web server owns TLS termination and NFS itself remains bound to loopback.

### Containerized backup storage node

`docker/storage/Dockerfile` builds the backup-storage profile for Docker and TrueNAS SCALE. The container uses UNFS3 as a userspace NFSv3 server on an unprivileged loopback-only port, so it does not require privileged mode, added Linux capabilities, host mount access, or the host kernel NFS server.

```bash
docker build -f docker/storage/Dockerfile -t blaize/litevmm-storage:latest .
docker run -d --name litevmm-storage -p 5186:5186 -p 5187:5187 -e VMAPI_HTTP_USER=admin -e VMAPI_HTTP_PASSWORD='choose-a-strong-password' -v litevmm-storage-data:/var/lib/vmapi blaize/litevmm-storage:latest
```

Port `5186` is the normal management HTTP port. Port `5187` is only needed when using the `dual` or `redirect` HTTPS policy. The userspace NFS endpoint stays inside the container and is reachable by peers only through `/backplane/storage`. Native LiteVMM installs continue to use the kernel NFS backend for every workload profile.

### HTTPS certificate management

LiteVMM can manage the management endpoint certificate and lets the administrator choose how HTTPS changes the existing HTTP listener.

- **Let's Encrypt** uses Certbot with the standalone HTTP-01 challenge. Certbot is installed automatically with LiteVMM. DNS must resolve to the host and TCP port 80 must be reachable during issuance and renewal.
- **CSR workflow** generates an RSA 2048, RSA 4096, or ECDSA P-256 private key plus a PKCS#10 CSR. The private key remains on the LiteVMM host. A pending CSR does not replace an active HTTPS certificate.
- **Signed CSR import** accepts the PEM certificate or full chain returned by an external CA and verifies that it matches both the retained CSR and private key before activating it.
- **Direct import** accepts an existing PEM certificate/full chain plus PEM private key and verifies that the public/private keys match before changing the endpoint.

Managed key material is stored under `/etc/vmapi/tls` on normal host installations. The backup container uses `/var/lib/vmapi/tls` so imported keys, the local CA, and CSRs persist with the backup data volume. Certificate changes are staged first. The explicit reload step offers three transport policies: `dual` keeps HTTP on the existing management port and adds HTTPS on `5187` by default; `redirect` keeps the HTTP listener but redirects it to the secondary HTTPS port; `replace` changes the existing management port from HTTP to HTTPS. `dual` is the compatibility-safe choice when peers already store an `http://` endpoint.

The administration UI shows the active certificate subject, issuer, SANs, validity dates, SHA-256 fingerprint, management mode, pending CSR state, HTTPS policy, and HTTPS port. When a certificate is staged, the UI does not reload the web server automatically. It asks which transport policy to apply, then waits for the HTTPS endpoint before redirecting the browser.

`Disable HTTPS, keep certificate` returns the management listener to HTTP and retains the certificate/key for later reuse. `Remove certificate + use HTTP` returns to HTTP, clears the active certificate state, and removes LiteVMM-managed endpoint certificate/key files. The LiteVMM local root CA is deliberately retained so removing one endpoint certificate does not destroy peer trust. Removing a Let's Encrypt certificate deletes its local Certbot material but does not request CA revocation.

Storage-container upgrades also reconcile the legacy persistence bug where the certificate files survived under `/var/lib/vmapi/tls` but the old persistent configuration still said `VMAPI_TLS_ENABLED=false`, `VMAPI_TLS_MODE=none`, and had blank certificate paths. Explicitly disabled TLS is marked separately and is never auto-enabled during recovery.

Certificate API routes:

```text
GET     /api/admin
GET     /api/admin/certificates
POST    /api/admin/certificates/letsencrypt   form: domain=...&email=...
POST    /api/admin/certificates/renew
POST    /api/admin/certificates/reload        form: transport=dual|redirect|replace&https_port=5187
POST    /api/admin/certificates/csr           form: domain=...&sans=...&organization=...&organizational_unit=...&country=...&state=...&locality=...&key_type=...
GET     /api/admin/certificates/csr
POST    /api/admin/certificates/signed        form: certificate=<PEM>
POST    /api/admin/certificates/import        form: certificate=<PEM>&private_key=<PEM>&domain=...
DELETE  /api/admin/certificates              disable HTTPS, retain active certificate material
POST    /api/admin/certificates/remove       remove active certificate material and use HTTP
```

### Install on a remote host over SSH

The supported setup path is to connect to the target Linux host over SSH, place the LiteVMM repository on that host, and run `install.sh` there. No separate deployment wrapper is required.

Prepare SSH access first. On Debian or Ubuntu:

```bash
sudo apt-get update
sudo apt-get install -y openssh-server git
sudo systemctl enable --now ssh
```

On Alpine:

```bash
sudo apk add openssh git
sudo rc-update add sshd default
sudo rc-service sshd start
```

From the workstation, connect to the target:

```bash
ssh YOUR_LOGIN@HOST
```

Then, on the remote host, clone LiteVMM:

```bash
git clone https://github.com/theonemule/LiteVMM.git
cd LiteVMM
```

For an existing installation, update the same working tree instead:

```bash
cd LiteVMM
git pull --ff-only
```

Choose exactly one installation profile:

```bash
# Backup only
sudo ./install.sh --profile backup --port 5186

# VM + backup
sudo ./install.sh --profile virtualization --port 5186

# Docker + backup
sudo ./install.sh --profile docker --port 5186

# VM + Docker + backup
sudo ./install.sh --profile virtualization-docker --port 5186
```

Omit `--profile` to use the interactive installer. The menu presents the same four choices in that order. Certbot is installed automatically on every LiteVMM host.

On Debian and Ubuntu, LiteVMM binds the management listener to loopback by default. Until HTTPS is configured, keep the SSH session open with local forwarding from the workstation:

```bash
ssh -L 5186:127.0.0.1:5186 YOUR_LOGIN@HOST
```

Then browse to `http://127.0.0.1:5186/`. Alpine uses Lighttpd on the configured management port, so firewall or network exposure should be restricted until HTTPS is enabled.

Re-running `install.sh` on the same host is the supported upgrade/reconciliation path. It updates packages, runtime files, services, authentication policy, and profile-specific components while preserving host state managed outside the source tree.


### Docker security boundary

The `vmapi` CGI worker is placed in the local `docker` group so its Docker shell APIs can use the Docker daemon socket. Access to the Docker socket is effectively **host-root-equivalent** because a Docker administrator can create containers with host mounts and other privileged resources. Therefore anyone authorized to the Docker endpoints should be treated as a host administrator.

## QEMU/KVM shell API

The main command is `vmctl`, with convenience wrappers such as `vm-create`, `vm-start` and `vm-stop`.

### Shared VM images

```bash
imagectl upload ~/iso/debian.iso
imagectl list
imagectl delete debian.iso
```

### Create a NAT VM

```bash
vm-create debian01 \
  --memory 4096 \
  --cpus 4 \
  --disk 40G \
  --iso debian.iso \
  --network nat \
  --autostart true
```

### Create a bridged VM

```bash
vm-create server01 \
  --memory 8192 \
  --cpus 4 \
  --disk 80G \
  --network bridge \
  --bridge br0
```

### VM lifecycle and editing

Running guests expose both graceful and immediate lifecycle actions. `vm-shutdown` sends QMP `system_powerdown` and waits for the guest to exit; `vm-restart` performs the same graceful shutdown before starting it again. `vm-stop` remains the immediate host-side power-off path, while `vm-reboot` sends QMP `system_reset` for an immediate virtual reset. Guests need working ACPI support for graceful shutdown.


```bash
vm-list
vm-show debian01
vm-status debian01
vm-start debian01
vm-stop debian01
vm-reboot debian01

vm-set debian01 memory 8192
vm-set debian01 cpus 6
vm-set debian01 autostart true
vm-set debian01 iso ''

vm-disk-add debian01 --size 100G --bus virtio
vm-disk-resize debian01 0 80G
vm-disk-set debian01 0 bus scsi
vm-disk-remove debian01 1 --delete-file

vm-nic-add debian01 --mode nat
vm-nic-add debian01 --mode bridge --bridge br0 --model virtio-net-pci
vm-nic-set debian01 1 bridge br1
vm-nic-remove debian01 1

vm-pci-add debian01 01:00.0
vm-pci-remove debian01 0

vm-console-info debian01
vm-command debian01
vm-delete debian01
```

Hardware changes require the VM to be stopped. PCI passthrough assumes host IOMMU/VFIO setup has already been performed.

## Docker shell API

The Docker side mirrors the VM lifecycle without inventing another state store.

```bash
docker-list
docker-show web
docker-status web
docker-create web nginx:latest
docker-start web
docker-stop web
docker-restart web
docker-delete web
```

### Create containers

```bash
docker-create web nginx:latest \
  --restart unless-stopped \
  --cpus 2 \
  --memory 1g \
  --publish 8080:80/tcp
```

Environment variables, Docker networks, volumes/bind mounts and labels are repeatable:

```bash
docker-create app ghcr.io/example/app:latest \
  --restart unless-stopped \
  --network appnet \
  --env MODE=production \
  --env LOG_LEVEL=info \
  --publish 8443:443 \
  --volume appdata:/data \
  --label role=frontend
```

An explicit container command can follow `--`:

```bash
docker-create sleeper alpine:latest -- sleep 3600
```

Limited runtime/resource editing maps directly to `docker container update`:

```bash
docker-update web cpus 4
docker-update web memory 2g
docker-update web restart always
```

### Docker image management

```bash
docker-imagectl list
docker-imagectl inspect alpine:latest
docker-imagectl pull alpine:latest
docker-imagectl tag alpine:latest local/alpine:test
docker-imagectl remove local/alpine:test
docker-imagectl remove alpine:latest --force
```

The Images page can also build an image from an uploaded tar or compressed-tar build context. LiteVMM streams the build context directly into `docker build`; it does not extract client-controlled archive members onto the host filesystem.

Docker's own image store remains authoritative. VM installation media in `/var/lib/vmapi/isos` is unrelated to Docker's image store.

For Docker profiles, LiteVMM also installs `/usr/local/bin/docker` as a thin federation shim when that path is free or already LiteVMM-managed. `/usr/bin/docker` remains the untouched native Docker CLI used by LiteVMM internals. With the normal `/usr/local/bin` path precedence, bare `docker images` and `docker image ls` show the federated catalog. `docker run` and `docker create` use the `litevmm-remote` OCI runtime automatically when the requested image exists only on a paired host. The peer's image rootfs remains remote and only the new container's writable layer is stored locally.

`docker pull IMAGE` is intentionally **not** federated. It delegates to the native Docker CLI and creates a normal local image copy. Commands with explicit `--platform`, `--pull`, or `--runtime` options also retain native Docker semantics instead of silently changing the requested behavior. All other Docker commands pass through unchanged. Set `LITEVMM_DOCKER_NATIVE=true` or call `/usr/bin/docker` directly to bypass the shim.

HTTP API container creation uses the same zero-copy rootfs preparation path. Docker Compose deployments currently remain native Docker Compose operations; Compose-referenced images therefore follow Docker's normal local pull behavior rather than the peer-rootfs runtime unless the Compose file explicitly configures that runtime itself.

### Federated image catalog and optional OCI registry

Docker profiles can optionally run a CNCF Distribution `registry:3` container bound only to `127.0.0.1:5000`. LiteVMM exposes the Registry v2 API at `/v2/` through the existing management web server, so the registry does not require a second remotely reachable port. Registry data persists under `/var/lib/vmapi/registry`.

The UI can publish a local image to this registry. A paired Docker-capable LiteVMM host can also pull from or push to the registry directly. Pairing is used to retrieve the registry credential without exposing the peer API credential to the browser; image layers then transfer through the peer's normal HTTPS registry endpoint. Peer registry transfers require HTTPS by default.

This registry is optional and is not the mechanism that makes peer images discoverable. The federated catalog uses the trusted LiteVMM peer API, while peer-backed containers read the source image rootfs through the NFS/WSS storage backplane. The OCI registry remains useful when an ordinary Registry v2 endpoint or an intentional copied image is required by software outside LiteVMM.

### Docker network management

```bash
docker-netctl list
docker-netctl inspect appnet
docker-netctl create appnet
docker-netctl create isolated \
  --driver bridge \
  --subnet 172.30.0.0/24 \
  --gateway 172.30.0.1 \
  --internal
docker-netctl remove appnet
```

### Docker volume management

```bash
docker-volumectl list
docker-volumectl inspect appdata
docker-volumectl create appdata
docker-volumectl remove appdata
```

The console exposes storage as a backend choice rather than requiring the storage service itself to run in Docker. Supported presets are:

- ordinary Docker-managed `local` volumes
- a host directory exposed through a bind-backed local volume
- NFS exports
- SMB/CIFS shares
- tmpfs memory-backed volumes
- arbitrary Docker volume drivers and repeated driver options
- LiteVMM peer volumes backed by the shared NFS/WSS storage backplane

For example, a host path or network share can be presented to a container as an ordinary named Docker volume. A LiteVMM peer volume follows the same Docker-facing model, but its directory resides on the peer-wide NFSv4 mount whose traffic travels through the existing HTTPS/WSS backplane. SMB credentials entered as local-driver options are visible to Docker administrators through volume inspection, so use a dedicated low-privilege share account.

## Resource monitoring

VMAPI 0.4 adds a deliberately small metrics layer. It does **not** install Prometheus, collect time-series data, or create a monitoring database. Each request returns a current JSON snapshot and the Bootstrap console polls the selected view every five seconds. The browser keeps only a short rolling history in memory for its sparkline graphs.

Shell access:

```bash
metrics-host
vm-metrics debian01
docker-metrics web
```

Equivalent direct command:

```bash
metricsctl host
metricsctl vm debian01
metricsctl container web
```

Host metrics include CPU utilization, logical CPU count/load average, memory usage, filesystem capacity for the VM storage filesystem, aggregate non-loopback network byte counters, and uptime.

VM metrics include:

- QEMU process CPU utilization normalized against the VM's configured vCPU count;
- QEMU host RSS versus configured VM RAM;
- per-disk and aggregate host-allocated image bytes versus virtual disk capacity;
- best-effort network counters for bridged NICs when the Linux bridge forwarding database can map the VM MAC to its TAP interface.

VM memory and disk figures are deliberately host-side measurements. Without a guest agent, VMAPI cannot truthfully report guest operating-system free memory or guest filesystem fullness. `qemu-img info -U` is used where available so image allocation can be inspected while a guest is running.

Docker container metrics use the Docker daemon's own runtime statistics for CPU, memory, network I/O, block I/O and PID counts. The API also reports configured CPU/memory limits and the container writable-layer/rootfs sizes. A container has no fixed virtual disk capacity by default, so Docker disk utilization is reported as bytes rather than a fake percentage.

## Host networking for VMs

QEMU NAT uses QEMU user-mode networking, so no host bridge is required. Bridged VM NICs use an existing Linux bridge such as `br0`. An optional VLAN ID (1-4094) turns a bridged VM NIC into an access port: LiteVMM creates a managed TAP device, assigns the selected VLAN as its untagged/PVID VLAN, and permits that VLAN on the bridge's non-VM uplink ports. The physical switch/uplink must carry the VLAN.

```bash
netctl interfaces
netctl bridges
```

### Persistent DHCP bridge for nested Hyper-V

Create the bridge with `eth0` as its explicit persisted member and select DHCP
for the **bridge**. VM TAP devices are runtime ports added by QEMU when a VM is
running; they are not saved bridge members and are not displayed as selectable
host interfaces.

VMAPI saves this definition under `/etc/vmapi/bridges` and restores it before
VM autostart on Alpine and Debian. Re-running `install.sh` preserves existing
bridge definitions. A guest installed from an Alpine ISO should choose DHCP for
its own `eth0` during `setup-alpine`; that guest configuration then survives
its reboot and installation.

If the LiteVMM host is itself a Hyper-V VM, the parent Hyper-V host must
allow the nested QEMU guest MAC addresses:

```powershell
Set-VMNetworkAdapter -VMName "alpine1" -MacAddressSpoofing On
```

This is an outer-host setting and persists when the nested Alpine guest is
reinstalled. Without it, the Linux bridge can forward DHCP broadcasts but the
Hyper-V switch discards replies for the nested guest MAC.

Docker networking is intentionally separate and is managed through `docker-netctl` / the Docker daemon.

## WSVPN TAP Layer-2 overlay over Lighttpd

The hub accepts `/overlay/NAME` on its existing HTTP(S) listener. Lighttpd owns the public endpoint, terminates TLS when HTTPS is enabled, authenticates the WebSocket upgrade using the paired credential, and proxies plaintext WebSocket traffic to a loopback-only WSVPN listener. WSVPN itself is not configured with the LiteVMM server certificate and does not expose a public listener. A spoke connects to the hub's normal `ws://` or `wss://` LiteVMM endpoint and verifies the paired host CA for WSS.

Create the same overlay name on both endpoints after completing pairing:

```sh
# Hub
sudo overlayctl create backend --bridge br-backend --role hub --peer SPOKE_NODE_ID --staged
# Spoke
sudo overlayctl create backend --bridge br-backend --role spoke --peer HUB_NODE_ID --staged
# After both are running, on the spoke
sudo overlayctl validate backend
# Then on each host, attach the TAP to its local bridge
sudo overlayctl activate backend
```

The staged test assigns temporary TAP addresses and proves ARP/ICMP crosses the authenticated WebSocket. Activation removes these addresses and attaches the TAP to the bridge. Test an active overlay using addresses of workloads on opposite hosts. The API exposes `POST /overlays/NAME/stage`, `/validate`, and `/activate`; creation accepts `staged=true`. Normal UI creation activates immediately.

A hub may select up to 16 paired spokes; each spoke selects exactly one hub. WSVPN runs in TAP mode with client-to-client forwarding, multiple MAC addresses, IP spoofing permitted for bridged guests, and unknown EtherTypes enabled so the overlay remains a transparent Layer-2 segment rather than an IP-only VPN. This permits protocols such as IPX in addition to ARP, IPv4 and IPv6. Generated WSVPN configuration and spoke authentication files are mode 0600.

The overlay service supervises WSVPN children, cleans them up on stop, and restarts after a child exits. `overlayctl list` and `show NAME` report actual process, TAP and bridge state. It does not create Docker networks or assign workload addresses.

### Overlay MTU

Overlays default to a 1500-byte MTU, the same as a guest's NIC. WSVPN preserves Ethernet frame boundaries over WebSocket and supports fragmentation when required by the transport. A smaller overlay MTU is a trap unless the guests use the same value: guests can continue sending 1500-byte frames that no longer fit the configured segment.

Overlays created before this default keep their stored MTU (formerly 1400). To change an existing overlay, run on **every** member host:

```sh
sudo overlayctl set-mtu backend 1500
```

On a bridge the overlay created, this moves every port, including running VM taps, to the new MTU and restarts the overlay transport (a brief reconnect). On a pre-existing bridge only the overlay TAP changes; set the other ports yourself. If you choose an MTU below 1500, configure the same MTU inside each guest.

### Replacing previous overlay transports

Stop attached workloads before replacing a segment. Run `overlayctl reset` on each endpoint to stop and remove LiteVMM's named TAP transports and generated hub routes, preserving paired hosts, bridges and workload configuration. Pull the current source and rerun `sudo ./install.sh`, then recreate the hub and spoke as above. Current installs use WSVPN instead of the earlier GOST transport.

### Validation

`tests/overlay-netns-test.sh` runs real WSVPN and Lighttpd in two disposable Linux network namespaces. Run as root with `VMAPI_TEST_WSVPN=/path/to/wsvpn`; it verifies HTTP Basic rejection, the Lighttpd offload/proxy boundary, TAP ARP/ICMP, full-size frames, raw EtherType `0x8137` traffic, active bridge traffic, supervisor cleanup and revocation. `tests/websocket-transport-test.sh` exercises the `websocat` backplane and console byte streams. `tests/overlay-pair-curl.sh` tests two deployed full-app hosts with Docker DHCP and ping endpoints.

Configuration references: [WSVPN](https://github.com/Doridian/wsvpn), [websocat](https://github.com/vi/websocat), [Lighttpd authentication](https://redmine.lighttpd.net/projects/lighttpd/wiki/Mod_auth), and [Lighttpd WebSocket proxy](https://redmine.lighttpd.net/projects/1/wiki/Docs_ModProxy).

## VM console

Each running graphical VM gets a VNC display bound to `127.0.0.1` by default, plus QMP and serial Unix sockets inside its VM directory.

```bash
vm-console-info debian01
```

On Alpine/lighttpd installs, the web console opens a same-origin noVNC tab. `consolectl` creates a short-lived token, allocates a loopback-only `websocat` WebSocket-to-TCP forwarder for that VM's QEMU VNC listener, and writes an exact `/console/ws/TOKEN` Lighttpd route. Multiple VM consoles can be active at the same time without exposing VNC ports.

The browser opens `/console.html`, imports the packaged noVNC RFB module from `/novnc/core/rfb.js`, and connects to the session-specific `/console/ws/TOKEN` path. It heartbeats the session every 30 seconds.

Stale sessions are groomed by `vmapi-console-gc`, an OpenRC service that runs `consolectl gc` periodically. Sessions also stop when the console tab closes cleanly.

## API command-line client

The installed `vmapi` command is a generic client for the HTTP management API. It does not duplicate the API as a second implementation. Every command is translated into an authenticated request to `/api`, so new API routes are usable without adding a new CLI subcommand.

```bash
export VMAPI_URL=http://127.0.0.1:5186
export VMAPI_USER=alice

vmapi get system
vmapi get vms
vmapi post docker/images/pull image=alpine:latest
vmapi post docker/containers name=web image=nginx:latest publish_0=8080:80
vmapi patch docker/containers/web field=memory value=2g
vmapi delete docker/images image=old:test force=true
```

If `VMAPI_PASSWORD` is not set, the client prompts for it without echoing it. `--password-stdin` is available for automation. Credentials are passed to `curl` through a temporary mode-0600 config file rather than on the curl process command line.

Raw upload and download endpoints use the same client:

```bash
vmapi put images/debian.iso --file ./debian.iso --content-type application/octet-stream
vmapi put compose/projects/demo --file ./compose.yaml --content-type application/yaml
vmapi get files/content --query path=/tmp/report.txt --output report.txt
```

A paired host can be addressed through the existing authenticated peer proxy without exposing or copying its peer credential:

```bash
vmapi --peer PEER_NODE_ID get docker/images
vmapi --peer PEER_NODE_ID post docker/images/expose image=alpine:latest
```

`--peer` uses LiteVMM's paired-host proxy, so the remote host's normal peer-API security restrictions still apply. Use `vmapi --help` for URL, TLS, query/form, raw-body, streaming, and output options.

## HTTP CGI API

The HTTP server passes `/api/` to one Bash CGI router through the dedicated fcgiwrap service. Forms use `application/x-www-form-urlencoded`. VM installation-media upload uses the raw request body.

### Host metrics and system information endpoints

```text
GET     /api/metrics
GET     /api/system
```

`/api/system` returns the host/OS/kernel identity, CPU and RAM inventory, IP interfaces and routes, storage devices and mounted filesystems, LiteVMM/QEMU/Docker/WSVPN/websocat/web-server/tool versions, and service state.

The web console polls this endpoint every five seconds while the Overview page is visible.

### VM endpoints

```text
GET     /api/vms
POST    /api/vms
GET     /api/vms/{name}
PATCH   /api/vms/{name}
DELETE  /api/vms/{name}
POST    /api/vms/{name}/start
POST    /api/vms/{name}/stop             # immediate power off
POST    /api/vms/{name}/shutdown         # graceful ACPI shutdown
POST    /api/vms/{name}/reboot           # immediate virtual reset
POST    /api/vms/{name}/restart          # graceful shutdown + start
GET     /api/vms/{name}/console
GET     /api/vms/{name}/console/session
POST    /api/vms/{name}/console/session
PATCH   /api/vms/{name}/console/session
DELETE  /api/vms/{name}/console/session
GET     /api/vms/{name}/metrics
POST    /api/vms/{name}/disks
PUT     /api/vms/{name}/disks/import/{filename}  query: format=qcow2|raw|vmdk&bus=virtio|sata|scsi
GET     /api/vms/{name}/disks/{index}/download
DELETE  /api/vms/{name}/disks/{index}
PATCH   /api/vms/{name}/disks/{index}
POST    /api/vms/{name}/nics
DELETE  /api/vms/{name}/nics/{index}
PATCH   /api/vms/{name}/nics/{index}
POST    /api/vms/{name}/pci
DELETE  /api/vms/{name}/pci/{index}
GET     /api/vms/{name}/cloud-init
PUT     /api/vms/{name}/cloud-init          form: user_data=...&hostname=...
DELETE  /api/vms/{name}/cloud-init

GET     /api/images                         # shared ISO/installer media
PUT     /api/images/{filename}              # .iso or .img
DELETE  /api/images/{filename}
GET     /api/images/{filename}               # download ISO/installer media
GET     /api/storage                          # config, disk, and ISO root paths
POST    /api/storage                          # form: kind=config|disks|isos&path=/absolute/path
GET     /api/networks
POST    /api/networks                 form: name=...&address=...&gateway=...&member_0=...&persist=true
DELETE  /api/networks?name=...

GET     /api/overlay
POST    /api/overlay                  form: role=...&local_cidr=...&endpoint=...&local_route_0=...&remote_route_0=...
DELETE  /api/overlay
POST    /api/overlay/restart
```

### Docker container endpoints

```text
GET     /api/docker/containers
POST    /api/docker/containers
GET     /api/docker/containers/{name}
PATCH   /api/docker/containers/{name}
DELETE  /api/docker/containers/{name}
POST    /api/docker/containers/{name}/start
POST    /api/docker/containers/{name}/stop
POST    /api/docker/containers/{name}/restart
GET     /api/docker/containers/{name}/metrics
GET     /api/docker/containers/{name}/logs?tail=300&follow=false
POST    /api/docker/containers/{name}/commit       form: image=...&message=...&pause=true
GET     /api/docker/containers/{name}/exec/session
POST    /api/docker/containers/{name}/exec/session form: shell=/bin/sh
PATCH   /api/docker/containers/{name}/exec/session
DELETE  /api/docker/containers/{name}/exec/session
```

Container logs are returned as `text/plain`. The web console can either fetch the current tail or stream `docker logs --follow` until the user stops the stream or closes the modal.

Interactive container terminals use `ttyd`, bound to `127.0.0.1:7681` and proxied through the platform web server at `/docker/terminal/`. VMAPI creates short-lived exec tokens through `dockerexecctl`; the terminal launches `docker exec -it CONTAINER /bin/sh` only when a valid token is supplied.

Snapshot image creation maps to `docker container commit` and creates a Docker image from the selected container.

Container creation supports these scalar form fields:

```text
name image hostname restart cpus memory network user workdir entrypoint read_only
```

Repeatable values use indexed fields:

```text
env_0, env_1, ...
publish_0, publish_1, ...
volume_0, volume_1, ...
label_0, label_1, ...
cmd_0, cmd_1, ...
```

Example:

```bash
curl -u alice -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'name=web&image=nginx:latest&restart=unless-stopped&cpus=2&memory=1g&publish_0=8080:80' \
  http://127.0.0.1:5186/api/docker/containers

curl -u alice -X POST \
  http://127.0.0.1:5186/api/docker/containers/web/start

curl -u alice -X PATCH \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'field=memory&value=2g' \
  http://127.0.0.1:5186/api/docker/containers/web
```

### Docker image endpoints

```text
GET     /api/docker/images
GET     /api/docker/images?image=alpine%3Alatest
GET     /api/docker/images/federated
POST    /api/docker/images/prepare     form: image=...   # local admin; prepare peer rootfs metadata without copying layers
POST    /api/docker/images/expose      form: image=...   # paired host; expose a local image as read-only rootfs
POST    /api/docker/images/pull        form: image=...   # explicit normal local Docker pull
POST    /api/docker/images/tag         form: source=...&target=...
PUT     /api/docker/images/build?tag=...&dockerfile=Dockerfile   raw tar build context
DELETE  /api/docker/images?image=...&force=true

GET     /api/docker/registry
POST    /api/docker/registry           form: username=...
DELETE  /api/docker/registry
GET     /api/docker/registry/catalog
POST    /api/docker/registry/push      form: source=...&repository=...
```

### Docker network endpoints

```text
GET     /api/docker/networks
POST    /api/docker/networks
GET     /api/docker/networks/{name}
DELETE  /api/docker/networks/{name}
```

Network create fields include `name`, `driver`, `subnet`, `gateway`, `internal`, `ipv6` and indexed `label_N` values.

### Docker volume endpoints

```text
GET     /api/docker/volumes
POST    /api/docker/volumes
GET     /api/docker/volumes/{name}
DELETE  /api/docker/volumes/{name}

GET     /api/docker/peer-volumes
POST    /api/docker/peer-volumes              form: peer_id=...&remote_name=...&name=...
GET     /api/docker/peer-volumes/{name}
DELETE  /api/docker/peer-volumes/{name}
```

Storage-backplane administration:

```text
GET     /api/backplane/status
GET     /api/backplane/docker-volumes
GET     /api/backplane/docker-volumes/{id}
DELETE  /api/backplane/docker-volumes/{id}?delete_data=true
```

Peer Docker volumes are directories on the shared NFSv4 backplane. The client-side Docker volume is only a bind-backed view of that directory.

### Live replication endpoints

```text
GET     /api/replications
POST    /api/replications                       form: name=...&peer_id=...&speed=...
GET     /api/replications/{vm}
DELETE  /api/replications/{vm}
GET     /api/replications/replicas              destination inventory
DELETE  /api/replications/replicas/{id}?delete_file=true
```

Replication has no per-disk allocation API or replication-specific data endpoint. QEMU writes the destination qcow2 file through the already-mounted `/backplane/storage` filesystem path.

## Design boundaries

This intentionally does **not** attempt to become libvirt, Kubernetes or Portainer.

On the VM side, host DHCP configuration, VFIO/IOMMU binding, snapshots, general storage pools, workload scheduling, automatic HA failover, RAM/CPU state replication, and distributed fencing remain outside this layer. Live replication maintains standby disk copies only. Host bridge creation is intentionally minimal: it creates Linux bridges, optionally attaches member interfaces and writes simple persistence where the host networking stack supports it.

On the Docker side, the project does not duplicate Docker metadata, orchestrate Swarm/Kubernetes, or become a general container platform. LiteVMM peer volumes use NFS over the existing WebSocket backplane rather than a custom filesystem. Native LiteVMM installs use kernel NFSv4 for every workload profile and the unprivileged storage container uses userspace NFSv3. The optional local registry is a loopback-bound CNCF Distribution service exposed through LiteVMM's existing HTTP(S) listener; Docker remains authoritative for containers, images, networks, and volumes.

The result is one lightweight management plane with two native backends:

- filesystem + QEMU/KVM for VMs;
- Docker daemon for containers/images/networks/volumes.
