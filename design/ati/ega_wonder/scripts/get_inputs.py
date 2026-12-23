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

DOSDAYS = "https://dosdays.co.uk/media/ati/EGA%20Wonder/"
DD_FILES = {   # original 1987 EGA Wonder, from https://dosdays.co.uk/topics/Manufacturers/ati/ati_ega_wonder.php
    "ATI%20EGA%20WONDER%20VER.%204.03%20ROM%2027C256.bin": ("rom403.bin",
        "988fe8da352a6cc0c8714e02deec7fceac511142e721d9c9bd0aea34678d626d"),
    "sms207.zip": ("sms207.zip",
        "0194a7e38cca03920bcefd91ed4cb902c3b2d35b8dae4c63d8208cfb7fdb27c0"),
    "ega_wonder_rev1_bmarshall.jpg": ("board_rev1.jpg",
        "71194982b452232de039bd89d976facce845e74e0190b2a57642243fe0bf3bb3"),
}

SMS_SHA256 = "8dc73b5efc4b1da1fbe77fb960c084e5a5b7ed312fa1a2a2ec2c4baf68f70705"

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
    for url, (name, digest) in DD_FILES.items():
        p = os.path.join(out, name)
        if not os.path.exists(p) or sha(p) != digest:
            urllib.request.urlretrieve(DOSDAYS + url, p)
        if sha(p) != digest:
            sys.exit(f"SHA-256 mismatch for {name}")
    subprocess.run(["unzip", "-oq", os.path.join(out, "sms207.zip"), "-d", os.path.join(out, "sms")], check=True)
    # sms207.exe is a PKZIP self-extractor holding SMS.COM (21 Jun 1989)
    subprocess.run(["unzip", "-oq", os.path.join(out, "sms", "sms207.exe"), "-d",
                    os.path.join(out, "sms")], check=True)
    if sha(os.path.join(out, "sms", "SMS.COM")) != SMS_SHA256:
        sys.exit("SHA-256 mismatch for SMS.COM")
    print("inputs OK in", out)

if __name__ == "__main__":
    main()
