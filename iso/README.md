# Native LiteVMM appliance

The x86-64 installer installs Alpine Linux and LiteVMM directly onto a selected
disk. Docker is not needed for installation or operation. The build uses Docker
only as a disposable Alpine mkimage build environment.

Build: `OUTDIR="$PWD/dist" tools/build-appliance-iso.sh`.

Write the ISO directly to a USB stick (Rufus DD image mode, or an equivalent raw-image writer); do not extract its files. The image contains a dedicated FAT32 EFI System Partition and fallback x86-64 EFI loader, plus legacy BIOS optical boot support. Disable Secure Boot and enable virtualization in firmware. Boot the USB stick. The installer starts at the local display or serial console without a username or password. Press Enter, select the installation disk,
and confirm ERASE. For firmware that rejects hybrid ISOs, use the [conventional FAT32 USB image or file archive](FAT32-USB.md). This destroys that disk's contents. Set a root recovery
password and separate web administrator credentials. Optionally choose a
management NIC for DHCP. Remove the media and reboot. First boot configures the
offline payload and starts the native services. The management interface is on
port 5186; use only a trusted management network. Configure TLS before exposing
the console to an untrusted network. Inspect /var/log/litevmm-firstboot.log if
initialization fails.

GitHub Actions requires valid GPT checksums, a non-overlapping FAT32 ESP and the fallback BOOTX64.EFI loader, then performs both BIOS optical and UEFI raw USB installs, each followed by a boot from the installed disk. UEFI uses fresh OVMF variables to exercise fallback boot. Actual physical hardware compatibility is not guaranteed. GitHub Actions builds and checksums the actual ISO on ci163-litevmm and verifies installation
and native KVM guest lifecycle on a physical self-hosted KVM runner (isolated QA container with only the hardware KVM device passed through) before
publication. The optional remote storage companion is distributed separately:
`docker pull ghcr.io/theonemule/litevmm-storage:1.0.0`.
