#!/usr/bin/env python3
"""Materialize the pinned MITS 4K BASIC 3.2 tape from the shared software store."""
import hashlib
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store


def main():
    target = store.materialize("altair_4k_basic_32", ROOT / "work" / "4kbas32.tap")
    data = target.read_bytes()
    print(f"4K BASIC 3.2 tape verified: {len(data)} bytes, sha256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
