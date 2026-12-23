#!/usr/bin/env python3
"""Build the P5 Doom disk from public PC DOS 3.30 and Doom 1.9 shareware inputs.

The base is the PCjs 20 MB PC DOS 3.30 disk (615 cylinders, 4 heads,
17 sectors). Its MBR, boot sector, IBMBIO.COM, IBMDOS.COM and COMMAND.COM
are kept in place. All other files are removed and the data area beyond
COMMAND.COM is cleared. The script then writes the layout that the scalar
bench checks: DOOM.EXE at cluster 798 (load image at LBA 3317), DOOM1.WAD
directly after it and the 22-byte CONFIG.SYS in root slot 3 at LBA 12900.

    python3 tb/prepare_doom_disk.py PCDOS330-WIN310-VGA.json doom19s.zip work/doom.img

doom19s.zip is the id Software 1.9 shareware release from the idgames
archive (idstuff/doom/doom19s.zip). The output stays under ignored work/.
"""
import hashlib
import io
import json
import struct
import sys
import zipfile
from pathlib import Path

PCJS_SHA256 = "5eecfba38d881f48ab75b4b5e19c5420518836870483f5725aba9564a86fe4c3"
DOOM19S_SHA256 = "cacf0142b31ca1af00796b4a0339e07992ac5f21bc3f81e7532fe1b5e1b486e6"
FILE_SHA256 = {
    "DOOM.EXE": "b8020523561a5ad9706e009a52d61c578f37faafd85ac471962308406292ce27",
    "DOOM1.WAD": "1d7d43be501e67d927e415e0b8f3e29c3bf33075e859721816f652a526cac771",
}
GEOMETRY = (615, 4, 17)
CONFIG = b"FILES=30\r\nBUFFERS=80\r\n"
AUTOEXEC = (b"@ECHO OFF\r\nECHO DOOM BOOT START\r\n"
            b"DOOM -warp 1 1 -skill 2 -nosound -nomouse -nojoy\r\n")
# Root slot, 8.3 name, first cluster. Slots 0-2 keep the PC DOS system files.
LAYOUT = (
    (3, b"CONFIG  SYS", 3194),
    (4, b"AUTOEXECBAT", 3195),
    (5, b"DOOM    EXE", 798),
    (6, b"DOOM1   WAD", 1145),
)
SYSTEM = (b"IBMBIO  COM", b"IBMDOS  COM", b"COMMAND COM")
# 1 January 1995, 00:00, the release date of the shareware files.
DOS_DATE, DOS_TIME = ((1995 - 1980) << 9) | (2 << 5) | 1, 0


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def pcjs_image(archive):
    if sha256(archive) != PCJS_SHA256:
        raise SystemExit("PC DOS disk does not match the pinned PCjs PCDOS330-WIN310-VGA.json")
    disk = bytearray()
    for cylinder in json.loads(archive)["diskData"]:
        for track in cylinder:
            for sector in track:
                words = sector["d"]
                # PCjs omits trailing words that repeat the last word.
                if sector["l"] != 512 or not 1 <= len(words) <= 128:
                    raise ValueError("invalid PCjs sector")
                disk += struct.pack("<128i", *words, *([words[-1]] * (128 - len(words))))
    if len(disk) != GEOMETRY[0] * GEOMETRY[1] * GEOMETRY[2] * 512:
        raise ValueError("wrong disk size")
    return disk


def doom_files(archive):
    if sha256(archive) != DOOM19S_SHA256:
        raise SystemExit("doom19s.zip does not match the pinned 1.9 shareware release")
    with zipfile.ZipFile(io.BytesIO(archive)) as outer:
        # DOOMS_19.1 and DOOMS_19.2 split one PKZIP self-extractor.
        sfx = outer.read("DOOMS_19.1") + outer.read("DOOMS_19.2")
    with zipfile.ZipFile(io.BytesIO(sfx)) as inner:
        files = {name: inner.read(name) for name in FILE_SHA256}
    for name, digest in FILE_SHA256.items():
        if sha256(files[name]) != digest:
            raise SystemExit(f"unexpected {name}")
    return files


def build(disk, files):
    volume = struct.unpack_from("<I", disk, 0x1C6)[0] * 512
    sector, spc, reserved, fats, entries = struct.unpack_from("<HBHBH", disk, volume + 11)
    fat_sectors = struct.unpack_from("<H", disk, volume + 22)[0]
    total = struct.unpack_from("<H", disk, volume + 19)[0] or struct.unpack_from("<I", disk, volume + 32)[0]
    fat = volume + reserved * sector
    root = fat + fats * fat_sectors * sector
    data = root + entries * 32
    cluster_bytes = spc * sector
    clusters = (total - (data - volume) // sector) // spc + 2
    assert (sector, spc, reserved, fats, entries, fat_sectors) == (512, 4, 1, 2, 512, 41)
    assert (volume // 512, root // 512, data // 512) == (17, 100, 132)

    # Keep the system files and their FAT chains, then release everything else.
    keep_end = 2
    for slot, name in enumerate(SYSTEM):
        entry = root + slot * 32
        if bytes(disk[entry:entry + 11]) != name:
            raise SystemExit(f"root slot {slot} is not {name!r}")
        first, size = struct.unpack_from("<HI", disk, entry + 26)
        assert first == keep_end
        keep_end += -(-size // cluster_bytes)
    table = bytearray(fat_sectors * sector)
    table[:keep_end * 2] = disk[fat:fat + keep_end * 2]
    disk[root + 3 * 32:data] = bytes(data - root - 3 * 32)
    disk[data + (keep_end - 2) * cluster_bytes:volume + total * sector] = \
        bytes(volume + total * sector - data - (keep_end - 2) * cluster_bytes)

    contents = {b"CONFIG  SYS": CONFIG, b"AUTOEXECBAT": AUTOEXEC,
                b"DOOM    EXE": files["DOOM.EXE"], b"DOOM1   WAD": files["DOOM1.WAD"]}
    used = set(range(keep_end))
    for slot, name, first in LAYOUT:
        body = contents[name]
        count = -(-len(body) // cluster_bytes)
        chain = range(first, first + count)
        if used & set(chain) or chain[-1] >= clusters:
            raise ValueError(f"cluster overlap for {name!r}")
        used |= set(chain)
        for cluster in chain:
            struct.pack_into("<H", table, cluster * 2, cluster + 1 if cluster != chain[-1] else 0xFFFF)
        offset = data + (first - 2) * cluster_bytes
        disk[offset:offset + len(body)] = body
        entry = root + slot * 32
        disk[entry:entry + 32] = name + bytes((0x20,)) + bytes(10) + struct.pack(
            "<HHHI", DOS_TIME, DOS_DATE, first, len(body))
    for copy in range(fats):
        disk[fat + copy * fat_sectors * sector:fat + (copy + 1) * fat_sectors * sector] = table

    # Checks against the fixed sectors in tb_scalar.sv.
    assert data // 512 + (798 - 2) * spc + 1 == 3317
    assert data // 512 + (3194 - 2) * spc == 12900
    assert 1145 == 798 + -(-len(files["DOOM.EXE"]) // cluster_bytes)
    assert 3194 == 1145 + -(-len(files["DOOM1.WAD"]) // cluster_bytes)
    return disk


def main(pcjs, doom, output):
    disk = build(pcjs_image(Path(pcjs).read_bytes()), doom_files(Path(doom).read_bytes()))
    Path(output).write_bytes(disk)
    print(f"{output}: {len(disk)} bytes, SHA-256 {sha256(disk)}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    main(*sys.argv[1:])
