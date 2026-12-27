#!/usr/bin/env python3
"""Fetch the Mojon Twins SG-1000 homebrew games from their archive.org items
(released by the authors under CC BY-NC-SA 3.0) and verify SHA-256 hashes.
Files land in work/roms/ only; they never enter Git.
"""
import hashlib
import io
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

BASE = "https://archive.org/download/"
ALLOWED_HOSTS = ("archive.org", ".archive.org")   # downloads redirect to ia*.
# (item/file, archive member or None, output name, sha256 of the ROM)
ROMS = [
    ("SG1000-CherilPerilsClassic/mojon-twins--cheril-perils-classic--sega-8bit.zip",
     "mojon-twins--cheril-perils-classic--ntsc.sg", "cheril_perils.sg",
     "a112905211b2e73ae6a28c9871c54a9e5a92257c444a168a13b9ed52032dcd7f"),
    ("SG1000-SuperUwol/mojon-twins--super-uwol.sg", None, "super_uwol.sg",
     "6585fe9b66bb24875c7a971782ce3c602e15e44b68c229993f1082192f7121c7"),
    ("SG1000-JetPacoJetPuri/mojon-twins--jet-paco-and-jet-puri--sega-8-bit.zip",
     "mojon-twins--jet_paco_and_jet_puri--ntsc.sg", "jet_paco.sg",
     "0cbd1429f1cfee4dce0eb5cff524fe56b0f7c5109d30041e196b26786b777580"),
]


def check_url(url):
    parts = urllib.parse.urlsplit(url)
    host = parts.hostname or ""
    if parts.scheme != "https" or not (
            host == ALLOWED_HOSTS[0] or host.endswith(ALLOWED_HOSTS[1])):
        raise SystemExit(f"download target rejected by allowlist: {url}")


def fetch(url):
    check_url(url)
    request = urllib.request.Request(url, headers={"User-Agent": "ai-hw-engineer"})
    with urllib.request.urlopen(request, timeout=180) as response:
        check_url(response.geturl())
        return response.read()


def main():
    out = Path(__file__).resolve().parents[1] / "work" / "roms"
    out.mkdir(parents=True, exist_ok=True)
    for path, member, name, sha256 in ROMS:
        target = out / name
        if not target.exists():
            data = fetch(BASE + path)
            if member:
                data = zipfile.ZipFile(io.BytesIO(data)).read(member)
            if hashlib.sha256(data).hexdigest() != sha256:
                raise SystemExit(f"SHA-256 mismatch: {path}")
            target.write_bytes(data)
        elif hashlib.sha256(target.read_bytes()).hexdigest() != sha256:
            raise SystemExit(f"SHA-256 mismatch in cached file: {target}")
        print(f"verified {name}")


if __name__ == "__main__":
    main()
