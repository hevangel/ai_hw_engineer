#!/usr/bin/env python3
"""Build a bootable PC DOS 3.30 disk with shareware Doom 1.9 or Quake 1.06.

    prepare_game_disk.py doom  PCDOS330-WIN310-VGA.json doom19s.zip  doom.img
    prepare_game_disk.py quake PCDOS330-WIN310-VGA.json quake106.zip quake.img

The inputs are the archives as published; their SHA-256 values are checked.
Quake needs the `lha` command. AUTOEXEC.BAT starts a timed demo, so that the
frames do not depend on the speed of the machine. For Quake a fixed
host_framerate does the same for the console and effects, and -stdvid keeps
the console text independent of the video BIOS. Outputs hold copyrighted
shareware: keep them out of the repository.
"""
import hashlib
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "intel_pentium/p5/tb"))
from prepare_doom_disk import doom_files, pcjs_image  # noqa: E402

QUAKE106_SHA256 = "ec6c9d34b1ae0252ac0066045b6611a7919c2a0d78a3a66d9387a8f597553239"
CONFIG = b"FILES=30\r\nBUFFERS=80\r\n"
DOS_DATE = ((1996 - 1980) << 9) | (1 << 5) | 1
# The Bochs BIOS leaves CR0.CD and CR0.NW set, as after RESET. The BIOS of an
# Am5x86 board turns the cache on; this .COM program does that instead:
#   WBINVD / MOV EAX,CR0 / AND EAX,9FFFFFFFh / MOV CR0,EAX / RET
CACHE_ON = bytes.fromhex("0f09 0f20c0 6625ffffff9f 0f22c0 c3")
SYSTEM = (b"IBMBIO  COM", b"IBMDOS  COM", b"COMMAND COM")


def quake_files(archive):
    if hashlib.sha256(archive).hexdigest() != QUAKE106_SHA256:
        raise SystemExit("quake106.zip does not match the pinned 1.06 shareware release")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch, "quake106.zip")
        source.write_bytes(archive)
        with zipfile.ZipFile(source) as outer:
            outer.extract("resource.1", scratch)
        subprocess.run(["lha", "xq", "resource.1"], cwd=scratch, check=True)
        return {"QUAKE.EXE": Path(scratch, "quake.exe").read_bytes(),
                "CWSDPMI.EXE": Path(scratch, "cwsdpmi.exe").read_bytes(),
                "ID1": {"PAK0.PAK": Path(scratch, "id1/pak0.pak").read_bytes()}}


def dos_name(name):
    stem, _, extension = name.partition(".")
    return stem.ljust(8).encode() + extension.ljust(3).encode()


def write_files(disk, files):
    """Keep the three PC DOS system files and replace everything else."""
    volume = struct.unpack_from("<I", disk, 0x1C6)[0] * 512
    sector, spc, reserved, fats, entries, total = struct.unpack_from("<HBHBHH", disk, volume + 11)
    total = total or struct.unpack_from("<I", disk, volume + 32)[0]
    fat_sectors = struct.unpack_from("<H", disk, volume + 22)[0]
    fat = volume + reserved * sector
    root = fat + fats * fat_sectors * sector
    data = root + entries * 32
    cluster_bytes = spc * sector
    clusters = (volume + total * sector - data) // cluster_bytes + 2
    table = bytearray(fat_sectors * sector)
    table[:4] = disk[fat:fat + 4]
    free = 2
    for slot, name in enumerate(SYSTEM):
        if bytes(disk[root + slot * 32:root + slot * 32 + 11]) != name:
            raise SystemExit(f"root slot {slot} is not {name!r}")
        first, size = struct.unpack_from("<HI", disk, root + slot * 32 + 26)
        assert first == free
        free += -(-size // cluster_bytes)
    table[4:free * 2] = disk[fat + 4:fat + free * 2]
    disk[root + len(SYSTEM) * 32:data] = bytes(data - root - len(SYSTEM) * 32)
    disk[data + (free - 2) * cluster_bytes:volume + total * sector] = \
        bytes(volume + total * sector - data - (free - 2) * cluster_bytes)

    def store(body):
        nonlocal free
        first, count = free, max(1, -(-len(body) // cluster_bytes))
        free += count
        if free > clusters:
            raise SystemExit("disk full")
        for cluster in range(first, free):
            struct.pack_into("<H", table, cluster * 2, cluster + 1 if cluster + 1 < free else 0xFFFF)
        offset = data + (first - 2) * cluster_bytes
        disk[offset:offset + len(body)] = body
        return first

    def entry(name, attribute, first, size):
        return name + bytes((attribute,)) + bytes(10) + struct.pack("<HHHI", 0, DOS_DATE, first, size)

    listing = b""
    for name, body in files.items():
        if isinstance(body, dict):
            inner = b"".join(entry(dos_name(n), 0x20, store(b), len(b)) for n, b in body.items())
            own = free
            store(entry(b".          ", 0x10, own, 0) + entry(b"..         ", 0x10, 0, 0) + inner)
            listing += entry(dos_name(name), 0x10, own, 0)
        else:
            listing += entry(dos_name(name), 0x20, store(body), len(body))
    disk[root + len(SYSTEM) * 32:root + len(SYSTEM) * 32 + len(listing)] = listing
    for copy in range(fats):
        offset = fat + copy * fat_sectors * sector
        disk[offset:offset + len(table)] = table


GAMES = {
    "doom": (doom_files, "DOOM -timedemo demo1 -nosound -nomouse -nojoy"),
    "quake": (quake_files, "QUAKE -stdvid -nosound -nocdaudio -nojoy -nolan -noserial "
              "+host_framerate 0.05 +timedemo demo1"),
}


def main(game, pcdos, archive, output):
    read, command = GAMES[game]
    disk = pcjs_image(Path(pcdos).read_bytes())
    # Quake's DJGPP loader needs a PATH to find itself in the DOS 3.30 environment.
    startup = (f"@ECHO OFF\r\nPATH C:\\\r\nCACHEON\r\nECHO {game.upper()} BOOT START\r\n"
               f"{command}\r\n").encode()
    write_files(disk, {"CONFIG.SYS": CONFIG, "AUTOEXEC.BAT": startup,
                       "CACHEON.COM": CACHE_ON,
                       **read(Path(archive).read_bytes())})
    Path(output).write_bytes(disk)
    print(f"{output}: SHA-256 {hashlib.sha256(disk).hexdigest()}")


if __name__ == "__main__":
    if len(sys.argv) != 5 or sys.argv[1] not in GAMES:
        raise SystemExit(__doc__)
    main(*sys.argv[1:])
