#!/usr/bin/env python3
"""Fetch and verify ATI's EGA Wonder 800+ install disks (copyrighted, never committed).

usage: get_inputs.py WORK_DIR
Downloads 800pd1.zip / 800pd2.zip from the archive.org item `ati-ega-wonder`,
checks SHA-256, and unpacks every .ATI (PKZIP) member into WORK_DIR/inputs/<name>/.
"""
import hashlib, os, subprocess, sys, urllib.request

BASE = "https://archive.org/download/ati-ega-wonder/"
DISKS = {
    "800pd1.zip": "13162982e578439df278ea42edefe2a2a51950c085e98c0adde950dca3757371",
    "800pd2.zip": "6f95077ad44f3483d2a192d0263c571c5c5640cfcf9ecb47fc72a1e8b493d53a",
}
FILES = {  # extracted from 800ROOT.ATI
    "800ROOT/ECONFIG.COM": "88bf0442d3f31390037731e345f31456f26fce056f99eec10cc50a5191d1c517",
    "800ROOT/ESETUP.COM": "b4bb08175c0a766395227ba5696d62663a605806573015f7991d517c5fd68bd7",
    "800ROOT/ATI-INFO.COM": "e8dc320dc7c396d27b016d559f7a673bd2fdf551c6ef935c1fa5b152c2ef49d4",
    "800ROOT/ETEST.COM": "f26c118ad0472c02778dd7700bfbd4c02aaac5d9c8f80abb69e2c5b7b07ea186",
}

def sha(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()

def main():
    work = sys.argv[1]
    out = os.path.join(work, "inputs"); os.makedirs(out, exist_ok=True)
    for name, digest in DISKS.items():
        p = os.path.join(out, name)
        if not os.path.exists(p) or sha(p) != digest:
            urllib.request.urlretrieve(BASE + name, p)
        if sha(p) != digest:
            sys.exit(f"SHA-256 mismatch for {name}")
        d = os.path.join(out, name[:-4]); os.makedirs(d, exist_ok=True)
        subprocess.run(["unzip", "-oq", p, "-d", d], check=True)
        for f in os.listdir(d):
            if f.endswith(".ATI"):
                # PKZIP 1.x shrink/implode: needs Info-ZIP `unzip`
                subprocess.run(["unzip", "-oq", os.path.join(d, f), "-d",
                                os.path.join(out, f[:-4])], check=True)
    for rel, digest in FILES.items():
        p = os.path.join(out, rel)
        if sha(p) != digest:
            sys.exit(f"SHA-256 mismatch for {rel}")
    print("inputs OK in", out)

if __name__ == "__main__":
    main()
