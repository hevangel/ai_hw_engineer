#!/usr/bin/env python3
"""Create a bootable 10 MB FAT12 XT hard disk image using pinned PC DOS 3.30."""
import hashlib
import struct
from pathlib import Path

from create_disk import files as fat12_files

ROOT = Path(__file__).resolve().parents[1]


def find_pcdos330() -> Path:
    candidates = [
        ROOT / "work/reference/pcdos330.img",
        ROOT.parents[1] / "ibm_ps2_model30/work/reference/pcdos330.img",
    ]
    if len(ROOT.parents) > 3:
        candidates.append(ROOT.parents[3] / "system/ibm_ps2_model30/work/reference/pcdos330.img")
    for p in candidates:
        if p.exists():
            return p
    raise FileNotFoundError(f"Could not find pcdos330.img in {candidates}")


def main():
    disk = ROOT / "work/harddisk-dos330.img"
    if disk.exists() and disk.stat().st_size == 10653696 and any(disk.read_bytes()):
        print("Retained existing nonblank PC DOS 3.30 XT hard disk")
        return

    ref = ROOT / "work/reference"
    mbr = ref / "DOS.mbr"
    raw = mbr.read_bytes()
    if hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest() != "38f265836be4887fdf0396ae3b558dec65e95070":
        raise ValueError("pinned MBR integrity")

    dos330_path = find_pcdos330()
    dos330 = dos330_path.read_bytes()
    if len(dos330) != 737280:
        raise ValueError(f"Expected 720K PC DOS 3.30 image, got {len(dos330)} bytes")

    image = bytearray(10653696)
    image[:446] = raw[:446]
    struct.pack_into("<BBBBBBBBII", image, 446, 0x80, 1, 1, 0, 1, 3, 0x51, 0x31, 17, 20791)
    image[510:512] = b"\x55\xaa"

    boot = bytearray(dos330[:512])
    base = 17 * 512
    struct.pack_into("<HBHBHHBHHHH", boot, 11, 512, 8, 1, 2, 512, 20791, 0xF8, 8, 17, 4, 17)
    boot[0x1E] = 0
    boot[0x1F] = 0
    boot[0x1FD] = 0x80
    image[base : base + 512] = boot

    fat = bytearray(4096)
    fat[:3] = b"\xf8\xff\xff"
    cluster = 2
    root = base + 17 * 512
    data = base + 49 * 512

    def set_fat(c: int, value: int):
        off = c + c // 2
        pair = int.from_bytes(fat[off : off + 2], "little")
        pair = (pair & 0x000F) | (value << 4) if c & 1 else (pair & 0xF000) | value
        fat[off : off + 2] = pair.to_bytes(2, "little")

    entries = {}
    for name, entry, payload in fat12_files(dos330):
        entries.setdefault(name, (entry, payload))

    sys_order = [b"IBMBIO  COM", b"IBMDOS  COM", b"COMMAND COM"]
    for req in sys_order:
        if req not in entries:
            raise ValueError(f"Missing {req!r} in {dos330_path}")
    ordered = sys_order + [n for n in entries if n not in sys_order]

    for i, name in enumerate(ordered):
        entry, payload = entries[name]
        entry = bytearray(entry)
        count = (len(payload) + 4095) // 4096
        struct.pack_into("<H", entry, 26, cluster if count else 0)
        image[root + i * 32 : root + (i + 1) * 32] = entry
        image[data + (cluster - 2) * 4096 : data + (cluster - 2) * 4096 + len(payload)] = payload
        for n in range(count):
            set_fat(cluster + n, 0xFFF if n + 1 == count else cluster + n + 1)
        cluster += count

    image[base + 512 : base + 9 * 512] = fat
    image[base + 9 * 512 : base + 17 * 512] = fat
    disk.parent.mkdir(parents=True, exist_ok=True)
    disk.write_bytes(image)
    print(f"Created bootable PC DOS 3.30 306/4/17 FAT12 hard disk ({len(ordered)} files) at {disk}")


if __name__ == "__main__":
    main()
