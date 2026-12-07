#!/bin/sh
# Produce a conventional, file-copyable FAT32 UEFI installer from the qualified ISO.
set -eu
[ "$#" = 2 ] || exit 2
iso="$(realpath "$1")"
mkdir -p "$2"
out="$(realpath "$2")"
version=$(cat "$(dirname "$0")/../VERSION")
docker run --rm --mount "type=bind,src=$iso,dst=/input.iso,readonly" \
  --mount "type=bind,src=$out,dst=/out" \
  -e OWNER="$(id -u):$(id -g)" -e VERSION="$version" alpine:3.24 sh -ec '
    apk add --no-cache xorriso grub grub-efi mtools dosfstools python3 >/dev/null
    mkdir /media-tree
    xorriso -osirrox on -indev /input.iso -extract / /media-tree
    cd /media-tree
    test -f boot/vmlinuz-lts
    test -f boot/initramfs-lts
    test -d apks/x86_64
    printf "LiteVMM USB installer\n" > LITEVMM.USB
    # Search by marker, not the original ISO volume label (FAT labels are shorter).
    cat >/tmp/early.cfg <<EOF
search --no-floppy --file --set=root /LITEVMM.USB
set prefix=(\$root)/boot/grub
configfile /boot/grub/grub.cfg
EOF
    grub-mkimage -O x86_64-efi -d /usr/lib/grub/x86_64-efi -p /boot/grub \
      -c /tmp/early.cfg -o /media-tree/efi/boot/bootx64.efi \
      all_video disk part_gpt part_msdos linux normal configfile search search_fs_file fat cat echo ls test true help gzio efi_gop serial terminal
    # Single ordinary FAT32 partition, starting at 1 MiB, MBR EFI type.
    truncate -s 1023M /tmp/fat.img
    mkfs.fat -F 32 -n LITEVMM /tmp/fat.img
    for f in * .[^.]*; do
      [ -e "$f" ] || continue
      mcopy -i /tmp/fat.img -s "$f" ::
    done
    mdir -i /tmp/fat.img ::/efi/boot
    mdir -i /tmp/fat.img ::/apks
    python3 - <<PY
import os, struct, pathlib, shutil, zipfile
version=os.environ["VERSION"]
root=pathlib.Path("/media-tree")
out=pathlib.Path("/out")
image=out/f"litevmm-{version}-uefi-usb.img"
mbr=bytearray(512)
# First partition, bootable, EFI system type, LBA start and length.
struct.pack_into("<B3sB3sII",mbr,446,0x80,b"\\xfe\\xff\\xff",0xef,b"\\xfe\\xff\\xff",2048,1023*2048)
mbr[510:512]=b"\\x55\\xaa"
with image.open("wb") as f:
    f.write(mbr)
    f.seek(1024*1024)
    with open("/tmp/fat.img","rb") as src: shutil.copyfileobj(src,f)
with zipfile.ZipFile(out/f"litevmm-{version}-uefi-usb-files.zip","w",compression=zipfile.ZIP_STORED) as z:
    for p in sorted(root.rglob("*")):
        if p.is_file():
            z.write(p,p.relative_to(root))
PY
    cd /out
    sha256sum *.img *.zip > USB-SHA256SUMS
    chown "$OWNER" *.img *.zip USB-SHA256SUMS
  '
