#!/usr/bin/env python3
"""Convert the PCjs Windows 3.1 demo disk for a DOS standard-mode launch."""
import hashlib
import json
import struct
import sys
from pathlib import Path

from prepare_dos_disk import replace_startup_files

IMAGE_SHA256 = "5eecfba38d881f48ab75b4b5e19c5420518836870483f5725aba9564a86fe4c3"
STARTUP = {
    b"CONFIG  SYS": (
        b"FILES=30\r\nBUFFERS=30\r\nDEVICE=C:\\WINDOWS\\HIMEM.SYS\r\nSTACKS=9,256\r\n"
    ),
    b"AUTOEXECBAT": (
        b"@ECHO OFF\r\nPATH C:\\WINDOWS\r\nECHO STARTING WINDOWS 3.1\r\nWIN /S\r\n"
    ),
}


def prepare(source, destination):
    archive = source.read_bytes()
    if hashlib.sha256(archive).hexdigest() != IMAGE_SHA256:
        raise SystemExit("I486_WINDOWS_DISK does not match the pinned PCjs Windows 3.1 disk")
    disk = bytearray()
    for cylinder in json.loads(archive)["diskData"]:
        for track in cylinder:
            for sector in track:
                words = sector["d"]
                # PCjs omits trailing words when they repeat the last word.
                if sector["l"] != 512 or not 1 <= len(words) <= 128:
                    raise ValueError("invalid PCjs sector length")
                disk.extend(struct.pack("<128i", *words, *([words[-1]] * (128 - len(words)))))
    if len(disk) != 615 * 4 * 17 * 512:
        raise ValueError("wrong Windows disk size")
    replace_startup_files(disk, STARTUP)
    destination.write_bytes(disk)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
