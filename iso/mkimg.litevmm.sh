profile_litevmm() {
  profile_standard
  profile_abbrev="litevmm"
  title="LiteVMM $(cat "$LITEVMM_SOURCE/VERSION")"
  desc="Native x86-64 KVM virtualization appliance"
  arch="x86_64"
  hostname="litevmm"
  syslinux_serial="0 115200"
  kernel_cmdline="${kernel_cmdline:-} console=tty0 console=ttyS0,115200"
  apkovl="scripts/genapkovl-litevmm.sh"
  . "$LITEVMM_SOURCE/iso/packages.sh"
  apks="$apks $LITEVMM_APKS syslinux grub-bios grub-efi"
}
