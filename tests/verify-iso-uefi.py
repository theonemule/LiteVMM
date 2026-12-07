#!/usr/bin/env python3
"""Fail closed unless a raw USB image has a valid GPT and x64 FAT32 ESP."""
import struct, subprocess, sys, tempfile, uuid, zlib
from pathlib import Path

image = Path(sys.argv[1]).resolve()
size = image.stat().st_size
assert size % 512 == 0
sectors = size // 512
esp_guid = uuid.UUID('c12a7328-f81f-11d2-ba4b-00a0c93ec93b').bytes_le
with image.open('rb') as f:
    def read_at(offset, count):
        f.seek(offset)
        data = f.read(count)
        assert len(data) == count
        return data
    mbr = read_at(0, 512)
    assert mbr[510:] == b'\x55\xaa' and mbr[450] == 0xee, 'Protective MBR missing'
    def header(lba, other):
        h = read_at(lba * 512, 512)
        assert h[:8] == b'EFI PART'
        n, crc = struct.unpack_from('<II', h, 12)
        assert 92 <= n <= 512
        assert zlib.crc32(h[:16]+b'\0'*4+h[20:n]) == crc, 'GPT header CRC mismatch'
        current, backup, first, last = struct.unpack_from('<QQQQ', h, 24)
        assert (current, backup) == (lba, other)
        assert 1 < first <= last < sectors-1
        start, count, length, crc = struct.unpack_from('<QIII', h, 72)
        assert 0 < count <= 4096 and 128 <= length <= 4096
        table = read_at(start * 512, count * length)
        assert zlib.crc32(table) == crc, 'GPT entry CRC mismatch'
        return first, last, table, length
    first, last, table, length = header(1, sectors-1)
    assert (first, last, table, length) == header(sectors-1, 1)
    parts = []
    for i in range(0, len(table), length):
        e = table[i:i+length]
        if not any(e[:16]):
            continue
        a,b = struct.unpack_from('<QQ', e, 32)
        assert first <= a <= b <= last
        parts.append((a,b,e[:16]))
    parts.sort()
    assert all(a[1] < b[0] for a,b in zip(parts,parts[1:])), 'Overlapping GPT partitions'
    esps = [(a,b) for a,b,t in parts if t == esp_guid]
    assert len(esps) == 1, 'Expected exactly one EFI System Partition'
    a,b = esps[0]
    assert (b-a+1)*512 >= 64*1024*1024, 'ESP too small'
    boot = read_at(a*512,512)
    assert boot[510:] == b'\x55\xaa' and boot[82:90] == b'FAT32   '
    assert struct.unpack_from('<H',boot,11)[0] == 512
    assert struct.unpack_from('<I',boot,32)[0] <= b-a+1
with tempfile.TemporaryDirectory() as d:
    target=Path(d)/'bootx64.efi'
    subprocess.run(['mcopy','-i',f'{image}@@{a*512}','::/EFI/BOOT/BOOTX64.EFI',str(target)],check=True)
    pe=target.read_bytes()
    off=struct.unpack_from('<I',pe,0x3c)[0]
    assert pe[:2]==b'MZ' and pe[off:off+4]==b'PE\0\0'
    assert struct.unpack_from('<H',pe,off+4)[0]==0x8664, 'Not an x86-64 EFI executable'
    assert struct.unpack_from('<H',pe,off+24+68)[0]==10, 'Not an EFI application'
report=subprocess.check_output(['xorriso','-indev',str(image),'-report_el_torito','plain'],stderr=subprocess.STDOUT,text=True)
assert any('BIOS  y' in line for line in report.splitlines()), 'No BIOS El Torito boot entry'
assert any('UEFI  y' in line for line in report.splitlines()), 'No UEFI El Torito boot entry'
print('PASS: protective MBR, primary and backup GPT CRCs, non-overlapping FAT32 ESP, EFI/BOOT/BOOTX64.EFI and BIOS/UEFI optical entries')
