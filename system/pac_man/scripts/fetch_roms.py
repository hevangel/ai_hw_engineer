#!/usr/bin/env python3
"""Stage a user-supplied Midway Pac-Man program ROM set from a local ZIP."""

import argparse
import hashlib
from pathlib import Path
from zipfile import BadZipFile, ZipFile

# MAME pacman.cpp, ROM_START(pacman), ordered by load address.
ROMS = (
    ("pacman.6e", 0xc1e6ab10, "e87e059c5be45753f7e9f33dff851f16d6751181"),
    ("pacman.6f", 0x1a6fb2d4, "674d3a7f00d8be5e38b1fdc208ebef5a92d38329"),
    ("pacman.6h", 0xbcdd1beb, "8e47e8c2c4d6117d174cdac150392042d3e0a881"),
    ("pacman.6j", 0x817d94e3, "d4a70d56bb01d27d094d73db8667ffb00ca69cb9"),
)


def main():
    system = Path(__file__).resolve().parents[1]
    default_archive = system.parents[1] / "rom/puckman/puckman.zip"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="?", default=default_archive)
    args = parser.parse_args()

    chunks = []
    try:
        with ZipFile(args.archive) as archive:
            for name, crc, sha1 in ROMS:
                # Merged archives can store shared chips under another set name.
                for entry in archive.infolist():
                    if entry.file_size == 4096 and entry.CRC == crc:
                        data = archive.read(entry)
                        if hashlib.sha1(data).hexdigest() == sha1:
                            chunks.append(data)
                            break
                else:
                    parser.error(f"{args.archive} does not contain the verified {name} image")
    except (OSError, BadZipFile, RuntimeError) as error:
        parser.error(str(error))

    work = system / "work"
    work.mkdir(exist_ok=True)
    output = work / "pac_man.hex"
    temporary = output.with_suffix(".tmp")
    temporary.write_text("".join(f"{byte:02x}\n" for byte in b"".join(chunks)), encoding="ascii")
    temporary.replace(output)
    print("Staged four verified Pac-Man program ROMs in work/pac_man.hex")


if __name__ == "__main__":
    main()
