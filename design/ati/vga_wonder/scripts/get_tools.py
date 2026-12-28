#!/usr/bin/env python3
"""Fetch ATI's DOS utility disk (copyrighted, never committed).

usage: get_tools.py WORK_DIR   -> WORK_DIR/inputs/tools/{L43.COM,CLR.COM,...}
"""
import hashlib
import os
import sys
import urllib.request
import zipfile

URL = "https://dosdays.co.uk/media/drivers/graphics/ATI/ativtool.zip"
SHA = "46eeb2b5cdd6f22c071fff4258d3577e424c50b6260cbd1989115d9dac9ac5f9"
USED = ("L43.COM", "CLR.COM", "VVESA.COM", "VINSTALL.EXE")


def main():
    out = os.path.join(sys.argv[1], "inputs")
    os.makedirs(os.path.join(out, "tools"), exist_ok=True)
    path = os.path.join(out, "ativtool.zip")
    if not os.path.exists(path):
        urllib.request.urlretrieve(URL, path)
    with open(path, "rb") as f:
        got = hashlib.sha256(f.read()).hexdigest()
    if got != SHA:
        sys.exit(f"SHA-256 mismatch for ativtool.zip: {got}")
    with zipfile.ZipFile(path) as z:
        for name in USED:
            z.extract(name, os.path.join(out, "tools"))
    print("tools OK in", os.path.join(out, "tools"))


if __name__ == "__main__":
    main()
