#!/usr/bin/env python3
"""Materialize verified original Commodore 64 ROMs from the shared software store."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[1]
WORK = ROOT / "work"
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store

ROMS = [
    ("c64_basic_901226_01", "basic"),
    ("c64_kernal_901227_03", "kernal"),
    ("c64_chargen_901225_01", "chargen"),
]


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    catalog = store.load_catalog()
    for artifact_id, name in ROMS:
        entry = catalog[artifact_id]
        target = store.materialize(artifact_id, WORK / f"{name}.bin", catalog=catalog)
        data = target.read_bytes()
        (WORK / f"{name}.hex").write_text("".join(f"{b:02x}\n" for b in data))
        print(f"Verified {entry['output']} ({len(data)} bytes, SHA-1 {entry['sha1']})")


if __name__ == "__main__":
    main()
