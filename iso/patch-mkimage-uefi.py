#!/usr/bin/env python3
"""Retain Alpine optical boot, but replace the overlapping USB hybrid GPT."""
from pathlib import Path
import sys

p = Path(sys.argv[1])
s = p.read_text()
old = '-isohybrid-gpt-basdat'
assert s.count(old) == 1, 'Upstream hybrid layout changed; review this patch'
anchor = '# hybrid isolinux+efi boot'
assert s.count(anchor) == 1
s = s.replace(anchor, '''# hybrid isolinux+efi boot
			# A separate FAT32 ESP is discoverable on raw-written USB media.
			# Keep the original compact El Torito EFI image for optical boot.
			truncate -s 64M "${WORKDIR}/litevmm-usb-esp.img"
			mkfs.fat -F 32 -n LITEVMMEFI "${WORKDIR}/litevmm-usb-esp.img"
			mcopy -i "${WORKDIR}/litevmm-usb-esp.img" -s "${DESTDIR}/efi" ::
			''', 1)
s = s.replace(old, '''-partition_offset 16
				-append_partition 2 0xef ${WORKDIR}/litevmm-usb-esp.img
				-appended_part_as_gpt''', 1)
p.write_text(s)
