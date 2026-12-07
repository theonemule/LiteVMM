# Conventional FAT32 UEFI USB installer

For firmware that does not enumerate the hybrid optical ISO, use the separately
qualified USB image or the file-copy ZIP. Both are derived from the exact
same release ISO. Secure Boot must be disabled.

- Raw image: write the .img to the whole USB drive using a raw-image writer.
- File-copy ZIP: format an empty USB stick with one FAT32 partition (GPT EFI
  System Partition or MBR FAT32), then extract the entire ZIP directly to its
  root. Do not place the files in a subfolder. Verify EFI/BOOT/BOOTX64.EFI and
  LITEVMM.USB exist on the USB root filesystem (FAT is case insensitive).
- Boot the USB drive. The GRUB loader locates the installer by its marker file,
  independently of the FAT volume label. Press Enter at the installation console; no login is required.
- Installation erases the selected target disk; never select the installer USB.

The build verifies the input ISO checksum and performs a raw USB UEFI installation
and fresh-NVRAM disk reboot on CI163, including nested KVM and API tests. The
file archive contains the same filesystem contents as the raw image. Physical
firmware compatibility is not guaranteed.
