#!/usr/bin/env python3
"""Fetch and verify the VGA Wonder reference inputs (copyrighted, never committed).

usage: get_inputs.py WORK_DIR   -> WORK_DIR/inputs/{vgawonder_v3.bin,manual.pdf}
"""
import hashlib
import os
import sys
import urllib.request

FILES = {
    "vgawonder_v3.bin": (
        "https://raw.githubusercontent.com/86Box/roms/62ec4d09156e819f365ce5fd61e17bacf877a12e/"
        "video/ati18800/VGA_Wonder_V3-1.02.bin",
        "7a4d23d283ea0f6bc7b434b33ad68682638ec391e6a739738bf1a8d381633471"),
    "manual.pdf": (
        "https://dosdays.co.uk/media/ati/VGA%20Wonder/"
        "VGA%20Wonder%20Operation%20Manual%20(1st%20Edition,%20July%201988).pdf",
        "9b8dae58c40c3d913aff9797e6703a726b8891413e9e5d15696cf321e1cc2e3e"),
}


def main():
    out = os.path.join(sys.argv[1], "inputs")
    os.makedirs(out, exist_ok=True)
    for name, (url, digest) in FILES.items():
        path = os.path.join(out, name)
        if not os.path.exists(path):
            urllib.request.urlretrieve(url, path)
        with open(path, "rb") as f:
            got = hashlib.sha256(f.read()).hexdigest()
        if got != digest:
            sys.exit(f"SHA-256 mismatch for {name}: {got}")
    print("inputs OK in", out)


if __name__ == "__main__":
    main()
