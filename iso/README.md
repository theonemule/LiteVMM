# Native LiteVMM appliance

The x86-64 installer installs Alpine Linux and LiteVMM directly onto a selected
disk. Docker is not needed for installation or operation. The build uses Docker
only as a disposable Alpine mkimage build environment.

Build: `OUTDIR="$PWD/dist" tools/build-appliance-iso.sh`.

Boot the resulting ISO with virtualization enabled in firmware. Log in locally
as root on the live media, run `setup-litevmm`, select the installation disk,
and confirm ERASE. This destroys that disk's contents. Set a root recovery
password and separate web administrator credentials. Optionally choose a
management NIC for DHCP. Remove the media and reboot. First boot configures the
offline payload and starts the native services. The management interface is on
port 5186; use only a trusted management network. Configure TLS before exposing
the console to an untrusted network. Inspect /var/log/litevmm-firstboot.log if
initialization fails.

GitHub Actions builds and checksums the actual ISO on ci163-litevmm and verifies installation
and native KVM guest lifecycle on a physical self-hosted KVM runner (isolated QA container with only the hardware KVM device passed through) before
publication. The optional remote storage companion is distributed separately:
`docker pull ghcr.io/theonemule/litevmm-storage:1.0.0`.
