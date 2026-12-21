#!/usr/bin/env python3
"""Fetch and verify the external inputs of the ATI Graphics Solution model.

usage: get_inputs.py WORK_DIR

Everything is copyrighted third-party material. It is downloaded into the
ignored WORK_DIR/inputs/ folder and never committed.

1. IBM 5788005 MDA/CGA character ROM (8 KB), from the 86Box ROM set at a
   pinned commit. It stands in for ATI's undumped font ROM (spec A1). The
   glyph check below confirms the layout the RTL assumes: MDA 9x14 rows 0-7
   at 0000h, rows 8-13 at 0800h, CGA "thick" 8x8 at 1800h.
2. ATI "Graphics Solution Diskette V1.0" from minuszerodegrees.net: a zip
   holding a PKZIP self-extractor (disk_100.exe) that holds GS.EXE, another
   self-extractor holding the original diskette files. The PKZIP 1.x
   implode/shrink methods need Info-ZIP `unzip`.

Outputs: WORK_DIR/inputs/font_5788005.bin and .hex ($readmemh), and
WORK_DIR/inputs/ati_disk/{GSDEMO1.COM,MS.COM,GSDEMO1.C,IOX.ASM,README,...}.
"""
import hashlib
import os
import shutil
import subprocess
import sys
import urllib.request
import zipfile

FONT_URL = ("https://raw.githubusercontent.com/86Box/roms/"
            "c49ac7e96ee6737946e2e501308248f9564e734a/video/mda/mda.rom")
FONT_SHA256 = "37527f661580e5a09710051cec67422abfadf31c61b841537a91e7f27be19304"

DISK_URL = ("https://www.minuszerodegrees.net/manuals/ATI/"
            "ATI%20-%20Graphics%20Solution%20-%20Diskette%20version%201.00.zip")
DISK_SHA256 = "bc434d111b8c3cf5a522d630078c0e2d9161a301d90231581c39800f493bae90"

# Files the regressions use, with the hashes of the copies that were read
# while writing the spec (section 9).
DISK_FILES = {
    "GSDEMO1.COM": "f6e926e83c70034932ae17a664db8687ac1d09625be698abcaa75a024b985c7e",
    "GSDEMO1.C":   "40166fa4d5b250378d5bd1df5b876969032428c05406bbd05d606a935dfe4896",
    "MS.COM":      "896b26b7b8b00c8afd5db64683a90f88fe2b4be7987715bb1d8e0c4eafd21ef1",
    "ALLTEST.COM": "42369bf9452cebfb700f54fa8ba8f0827acc3ed2a4743321acae188266a8ccce",
}

# Expected glyph rows for 'A' (41h) in each font region.
GLYPH_CHECKS = {
    0x0000 + 0x41 * 8: bytes([0x00, 0x00, 0x08, 0x1C, 0x36, 0x63, 0x63, 0x7F]),
    0x0800 + 0x41 * 8: bytes([0x63, 0x63, 0x63, 0x00, 0x00, 0x00, 0x00, 0x00]),
    0x1800 + 0x41 * 8: bytes([0x30, 0x78, 0xCC, 0xCC, 0xFC, 0xCC, 0xCC, 0x00]),
}


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def fetch(url, path, digest):
    if not os.path.exists(path) or sha256(path) != digest:
        print(f"downloading {url}")
        req = urllib.request.Request(url, headers={"User-Agent": "curl/8.5.0", "Accept": "*/*"})
        with urllib.request.urlopen(req, timeout=60) as r, open(path, "wb") as f:
            shutil.copyfileobj(r, f)
    got = sha256(path)
    if got != digest:
        sys.exit(f"FAIL: {path} sha256 {got} != {digest}")


def unzip(archive, dest):
    if shutil.which("unzip") is None:
        sys.exit("FAIL: Info-ZIP unzip is required for PKZIP 1.x implode/shrink")
    subprocess.run(["unzip", "-o", "-q", archive, "-d", dest], check=True,
                   stdout=subprocess.DEVNULL)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    inputs = os.path.join(sys.argv[1], "inputs")
    os.makedirs(inputs, exist_ok=True)

    font = os.path.join(inputs, "font_5788005.bin")
    fetch(FONT_URL, font, FONT_SHA256)
    data = open(font, "rb").read()
    if len(data) != 8192:
        sys.exit("FAIL: font ROM is not 8 KB")
    for off, rows in GLYPH_CHECKS.items():
        if data[off:off + 8] != rows:
            sys.exit(f"FAIL: font layout check at {off:04X}h")
    with open(os.path.join(inputs, "font_5788005.hex"), "w") as f:
        f.write("\n".join(f"{b:02x}" for b in data) + "\n")
    print("font: IBM 5788005 verified (sha256, MDA and CGA glyph layout)")

    disk_zip = os.path.join(inputs, "gs_disk100.zip")
    fetch(DISK_URL, disk_zip, DISK_SHA256)
    stage = os.path.join(inputs, "disk_stage")
    disk = os.path.join(inputs, "ati_disk")
    for d in (stage, disk):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
    with zipfile.ZipFile(disk_zip) as z:
        z.extract("disk_100.exe", stage)
    unzip(os.path.join(stage, "disk_100.exe"), stage)
    unzip(os.path.join(stage, "GS.EXE"), disk)
    for name, digest in DISK_FILES.items():
        got = sha256(os.path.join(disk, name))
        if got != digest:
            sys.exit(f"FAIL: {name} sha256 {got} != {digest}")
    print(f"disk: ATI Graphics Solution Diskette V1.0 verified ({len(DISK_FILES)} files)")


if __name__ == "__main__":
    main()
