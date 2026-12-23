#!/usr/bin/env python3
"""Build the P5 Quake disk from public PC DOS 3.30 and Quake 1.06 shareware inputs.

The base is the same pinned PCjs 20 MB PC DOS 3.30 disk as the Doom disk
(615 cylinders, 4 heads, 17 sectors). Its MBR, boot sector, IBMBIO.COM,
IBMDOS.COM and COMMAND.COM stay in place; every other file is removed and
the data area beyond COMMAND.COM is cleared. The script then writes, with
contiguous clusters in this order:

    C:\\CONFIG.SYS  C:\\AUTOEXEC.BAT  C:\\CWSDPMI.EXE  C:\\QUAKE.EXE
    C:\\ID1\\       (subdirectory, one cluster)  C:\\ID1\\PAK0.PAK

    python3 tb/prepare_quake_disk.py PCDOS330-WIN310-VGA.json quake106.zip work/quake.img

quake106.zip is the id Software 1.06 shareware release from the idgames
archive (idstuff/quake/quake106.zip). Its resource.1 is an LHA 2.13L
self-extractor; the LHA archive starts 2 bytes before the first "-lh5-"
method tag (the header size and checksum bytes). The output stays under
ignored work/.
"""
import hashlib
import io
import struct
import sys
import zipfile
from pathlib import Path

import lhafile

from prepare_doom_disk import DOS_TIME, GEOMETRY, SYSTEM, pcjs_image, sha256

QUAKE106_SHA256 = "ec6c9d34b1ae0252ac0066045b6611a7919c2a0d78a3a66d9387a8f597553239"
FILE_SHA256 = {
    "QUAKE.EXE": "7cdb244122cc607cc6f162524bfcac60f6d11d8ca2ff07473d6cd962311161fb",
    "CWSDPMI.EXE": "0a890815df6cbdc052915a856c16944cedec825267e7b6e453c351a0cdc695f2",
    "ID1/PAK0.PAK": "35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af",
}
CONFIG = b"FILES=30\r\nBUFFERS=40\r\n"
# -mem 8 asks for the documented 8 MB default heap through malloc instead of
# dos_getmaxlockedmem() locking all free memory (WinQuake/sys_dos.c). -stdvid
# skips VESA detection; the other switches disable sound, CD audio, joystick,
# mouse and all network drivers (TECHINFO.TXT). +map start loads the start map
# directly instead of the demo loop.
COMMAND_LINE = b"QUAKE -mem 8 -nosound -nocdaudio -nojoy -nomouse -nolan -stdvid +map start"
# PATH must be nonempty. COMMAND.COM 3.30 starts the environment with an
# empty "PATH=". The go32stub v2.00T environment scan (stub offset 00A6h..00C4h)
# then takes the NUL after "PATH=" as the end of the block and reads its own
# program name from "MSPEC=C:\COMMAND.COM", so it cannot open QUAKE.EXE.
AUTOEXEC = (b"@ECHO OFF\r\nPATH C:\\\r\nECHO QUAKE BOOT START\r\n" + COMMAND_LINE + b"\r\n")
ATTR_DIRECTORY = 0x10
# 1 October 1996, 00:00, the release date of Quake 1.06.
DOS_DATE = ((1996 - 1980) << 9) | (10 << 5) | 1


def quake_files(archive):
    if sha256(archive) != QUAKE106_SHA256:
        raise SystemExit("quake106.zip does not match the pinned 1.06 shareware release")
    with zipfile.ZipFile(io.BytesIO(archive)) as outer:
        sfx = outer.read("resource.1")
    start = sfx.find(b"-lh5-") - 2
    if start < 0:
        raise SystemExit("resource.1 holds no LHA archive")
    lha = lhafile.LhaFile(io.BytesIO(sfx[start:]))
    files = {name: lha.read(name) for name in FILE_SHA256}
    for name, digest in FILE_SHA256.items():
        if sha256(files[name]) != digest:
            raise SystemExit(f"unexpected {name}")
    return files


def entry(name, attribute, first, size):
    return name + bytes((attribute,)) + bytes(10) + struct.pack("<HHHI", DOS_TIME, DOS_DATE, first, size)


def volume_layout(disk):
    """Return the FAT16 geometry of the PCjs partition and check it is unchanged."""
    volume = struct.unpack_from("<I", disk, 0x1C6)[0] * 512
    sector, spc, reserved, fats, entries = struct.unpack_from("<HBHBH", disk, volume + 11)
    fat_sectors = struct.unpack_from("<H", disk, volume + 22)[0]
    total = struct.unpack_from("<H", disk, volume + 19)[0] or struct.unpack_from("<I", disk, volume + 32)[0]
    fat = volume + reserved * sector
    root = fat + fats * fat_sectors * sector
    data = root + entries * 32
    assert (sector, spc, reserved, fats, entries, fat_sectors, total) == (512, 4, 1, 2, 512, 41, 41735)
    assert (volume // 512, root // 512, data // 512) == (17, 100, 132)
    return {"volume": volume, "fat": fat, "root": root, "data": data, "fats": fats,
            "fat_bytes": fat_sectors * sector, "cluster_bytes": spc * sector,
            "end": volume + total * sector, "clusters": (total - (data - volume) // sector) // spc + 2}


def build(disk, files):
    layout = volume_layout(disk)
    root, data, cluster_bytes = layout["root"], layout["data"], layout["cluster_bytes"]

    # Keep the system files and their FAT chains, then release everything else.
    keep_end = 2
    for slot, name in enumerate(SYSTEM):
        offset = root + slot * 32
        if bytes(disk[offset:offset + 11]) != name:
            raise SystemExit(f"root slot {slot} is not {name!r}")
        first, size = struct.unpack_from("<HI", disk, offset + 26)
        assert first == keep_end
        keep_end += -(-size // cluster_bytes)
    table = bytearray(layout["fat_bytes"])
    table[:keep_end * 2] = disk[layout["fat"]:layout["fat"] + keep_end * 2]
    disk[root + 3 * 32:data] = bytes(data - root - 3 * 32)
    free = data + (keep_end - 2) * cluster_bytes
    disk[free:layout["end"]] = bytes(layout["end"] - free)

    pak = files["ID1/PAK0.PAK"]
    # (directory cluster or None for root, slot, 8.3 name, attribute, body)
    plan = [
        (None, 3, b"CONFIG  SYS", 0, CONFIG),
        (None, 4, b"AUTOEXECBAT", 0, AUTOEXEC),
        (None, 5, b"CWSDPMI EXE", 0, files["CWSDPMI.EXE"]),
        (None, 6, b"QUAKE   EXE", 0, files["QUAKE.EXE"]),
        (None, 7, b"ID1        ", ATTR_DIRECTORY, None),
        ("ID1", 2, b"PAK0    PAK", 0, pak),
    ]
    need = sum(-(-len(body) // cluster_bytes) if body is not None else 1 for *_, body in plan)
    if keep_end + need > layout["clusters"]:
        raise SystemExit(f"Quake needs {need} clusters, {layout['clusters'] - keep_end} are free")

    next_cluster = keep_end
    id1 = None
    for parent, slot, name, attribute, body in plan:
        size = cluster_bytes if body is None else len(body)
        count = -(-size // cluster_bytes)
        first = next_cluster
        next_cluster += count
        for cluster in range(first, next_cluster):
            struct.pack_into("<H", table, cluster * 2, cluster + 1 if cluster != next_cluster - 1 else 0xFFFF)
        offset = data + (first - 2) * cluster_bytes
        if body is None:
            # A subdirectory starts with "." (itself) and ".." (0 for the root).
            id1 = offset
            body = entry(b".          ", ATTR_DIRECTORY, first, 0) + entry(b"..         ", ATTR_DIRECTORY, 0, 0)
            size = 0
        disk[offset:offset + len(body)] = body
        directory = root if parent is None else id1
        disk[directory + slot * 32:directory + slot * 32 + 32] = entry(name, attribute, first, size)
    for copy in range(layout["fats"]):
        start = layout["fat"] + copy * layout["fat_bytes"]
        disk[start:start + layout["fat_bytes"]] = table
    assert len(disk) == GEOMETRY[0] * GEOMETRY[1] * GEOMETRY[2] * 512
    return disk


def main(pcjs, quake, output):
    disk = build(pcjs_image(Path(pcjs).read_bytes()), quake_files(Path(quake).read_bytes()))
    Path(output).write_bytes(disk)
    print(f"{output}: {len(disk)} bytes, SHA-256 {sha256(disk)}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    main(*sys.argv[1:])
