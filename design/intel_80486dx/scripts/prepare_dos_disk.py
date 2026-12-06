#!/usr/bin/env python3
"""Prepare the pinned FreeDOS 1.4 LiteUSB image for an unattended boot."""
import hashlib
import struct
import sys
from pathlib import Path

IMAGE_SHA256 = "f539d456b792594bc3ca59d4e0f4c23d4f1fee73370c1390b2da245400718d36"
STARTUP = {
    b"FDCONFIGSYS": (
        b"DOS=LOW\r\nFILES=20\r\nBUFFERS=10\r\n"
        b"SHELL=C:\\COMMAND.COM C:\\ /P=C:\\FDAUTO.BAT\r\n"
    ),
    b"FDAUTO  BAT": b"@echo off\r\nver\r\necho I486 DOS BOOT OK\r\n",
}


def replace_startup_files(disk, startup):
    volume = struct.unpack_from("<I", disk, 0x1C6)[0] * 512
    sector_size, spc, reserved, fats, entries = struct.unpack_from("<HBHBH", disk, volume + 11)
    fat_sectors = struct.unpack_from("<H", disk, volume + 22)[0]
    root = volume + (reserved + fats * fat_sectors) * sector_size
    data = root + (entries * 32 + sector_size - 1) // sector_size * sector_size

    updated = set()
    for entry in range(root, root + entries * 32, 32):
        name = bytes(disk[entry:entry + 11])
        if name not in startup:
            continue
        cluster, old_size = struct.unpack_from("<HI", disk, entry + 26)
        contents = startup[name]
        if not (cluster >= 2 and len(contents) <= old_size <= spc * sector_size):
            raise SystemExit(f"unexpected startup file allocation: {name!r}")
        offset = data + (cluster - 2) * spc * sector_size
        disk[offset:offset + old_size] = contents.ljust(old_size, b"\0")
        struct.pack_into("<I", disk, entry + 28, len(contents))
        updated.add(name)
    if updated != startup.keys():
        raise SystemExit("missing startup files in boot disk")


def prepare(source, destination):
    disk = bytearray(source.read_bytes())
    if hashlib.sha256(disk).hexdigest() != IMAGE_SHA256:
        raise SystemExit("I486_DOS_DISK does not match the pinned FreeDOS 1.4 LiteUSB disk")
    replace_startup_files(disk, STARTUP)
    destination.write_bytes(disk)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
