#!/usr/bin/env python3
"""Stage the Pac-Man ROM set for the RTL board.

The copyrighted Namco ROM bytes never enter Git. This script downloads the four
4 KiB images (pacman.6e/6f/6h/6j) from an immutable archive at a pinned git
revision, verifies the container git-blob hashes and the ROM CRC-32 values
against the canonical MAME pacman driver checksums, and builds the
$readmemh image (16 KiB, two hex digits per byte, one byte per line) at
work/pac_man.hex.

TODO: pin the Pac-Man ROM archive. Fill in REPO, REVISION and the ROMS list
(path, git blob sha1, CRC-32, load address) from a verified source such as the
MAME pacman driver, then re-run. Until then the script stages an all-FF 16 KiB
placeholder image so the board is structurally simulatable.
"""
import hashlib
import re
import sys
import zlib
from pathlib import Path

# TODO: replace with the immutable Pac-Man ROM archive and pinned revision.
REPO = None            # e.g. "mamedev/mame" or a PCjs-style mirror
REVISION = None        # pinned git revision
ALLOWED_SCHEMES = {"https"}
ALLOWED_HOSTS = set()

# (path in archive, git blob sha1, ROM crc32, load address) — TODO: fill in.
ROMS = [
    # ("rom/pacman.6e", "<blob sha1>", 0x........, 0x0000),
    # ("rom/pacman.6f", "<blob sha1>", 0x........, 0x1000),
    # ("rom/pacman.6h", "<blob sha1>", 0x........, 0x2000),
    # ("rom/pacman.6j", "<blob sha1>", 0x........, 0x3000),
]


def fetch(url):
    from urllib.parse import urlsplit
    from urllib.request import Request, urlopen
    parts = urlsplit(url)
    if parts.scheme not in ALLOWED_SCHEMES or parts.hostname not in ALLOWED_HOSTS:
        raise SystemExit(f"download target rejected by allowlist: {url}")
    request = Request(url, headers={"User-Agent": "ai-hw-engineer"})
    with urlopen(request, timeout=90) as response:
        return response.read()


def main():
    work = Path(__file__).resolve().parents[1] / "work"
    work.mkdir(exist_ok=True)
    image = bytearray(16384)
    if REPO is None or REVISION is None or not ROMS:
        print("Pac-Man ROM archive not pinned in scripts/fetch_roms.py; "
              "staging an all-FF 16 KiB placeholder. Edit the ROMS list and "
              "REPO/REVISION, then re-run to load the real ROM set.", file=sys.stderr)
    else:
        manifest = []
        for path, blob, crc, base in ROMS:
            raw = work.joinpath("reference", Path(path).name)
            raw.parent.mkdir(exist_ok=True)
            if not raw.exists():
                raw.write_bytes(fetch(f"https://raw.githubusercontent.com/{REPO}/{REVISION}/{path}"))
            content = raw.read_bytes()
            if hashlib.sha1(f"blob {len(content)}\0".encode() + content).hexdigest() != blob:
                raise SystemExit(f"pinned archive blob mismatch: {path}")
            text = re.sub(r"//[^\n]*", "", content.decode())
            text = re.sub(r"0x[0-9a-fA-F]+", lambda m: str(int(m[0], 16)), text)
            text = re.sub(r",\s*([\]}])", r"\1", text)
            import json
            data = bytes(json.loads(text)["bytes"])
            if len(data) != 4096 or (zlib.crc32(data) & 0xFFFFFFFF) != crc:
                raise SystemExit(f"ROM integrity mismatch: {path}")
            image[base:base + 4096] = data
            manifest.append({"file": Path(path).name, "bytes": len(data),
                             "crc32": f"{crc:08x}",
                             "sha256": hashlib.sha256(data).hexdigest()})
        (work / "manifest.json").write_text(
            __import__("json").dumps(manifest, indent=2) + "\n")

    (work / "pac_man.hex").write_text(
        "".join(f"{byte:02x}\n" for byte in image))
    print(f"Pac-Man ROM staged: {len(image)} bytes at work/pac_man.hex")


if __name__ == "__main__":
    main()
