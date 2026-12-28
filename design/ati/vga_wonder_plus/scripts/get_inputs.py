#!/usr/bin/env python3
"""Fetch and verify the 28800 BIOS images (copyrighted, never committed).

usage: get_inputs.py WORK_DIR
The 64 KB images are also cut to their first 32 KB (*.lo32), which is what
the sweep runs.
"""
import hashlib
import os
import sys
import urllib.request

BASE = ("https://raw.githubusercontent.com/86Box/roms/"
        "62ec4d09156e819f365ce5fd61e17bacf877a12e/video/ati28800/")
FILES = {
    "bios.bin": "d34009de23877c632cee5221d1e1ac7d101d116040c37a0705be07991837fd3c",
    "ATI_VGAWonder_XL.bin": "6ab504977ccf14a577e153bb3b38f84d4f96f44e1a11afca3bdb8d6b1647122d",
    "VGAWonder1024D_XL_Plus_VGABIOS_U19.BIN":
        "576236f6c865221e446bbfe3fc1d7c12b1529d67beb6e54991560f31c7b6b4a5",
}


def main():
    out = os.path.join(sys.argv[1], "inputs")
    os.makedirs(out, exist_ok=True)
    for name, digest in FILES.items():
        path = os.path.join(out, name)
        if not os.path.exists(path):
            urllib.request.urlretrieve(BASE + name, path)
        with open(path, "rb") as f:
            data = f.read()
        got = hashlib.sha256(data).hexdigest()
        if got != digest:
            sys.exit(f"SHA-256 mismatch for {name}: {got}")
        with open(os.path.splitext(path)[0] + ".lo32", "wb") as f:
            f.write(data[:32768])
    print("inputs OK in", out)


if __name__ == "__main__":
    main()
