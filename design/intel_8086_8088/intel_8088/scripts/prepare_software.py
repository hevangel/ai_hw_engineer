#!/usr/bin/env python3
"""Materialize MIT-licensed Microsoft MS-DOS 1.25 DEBUG.COM from the shared store."""
from pathlib import Path
import sys

COMMIT = '2d04cacc5322951f187bb17e017c12920ac8ebe2'
ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[2]
DEST = ROOT / 'work/software'
LICENSE_URL = f'https://raw.githubusercontent.com/microsoft/MS-DOS/{COMMIT}/LICENSE'
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    store.materialize('msdos_125_debug_com', DEST / 'DEBUG.COM')
    license_path = DEST / 'LICENSE'
    if not license_path.exists():
        with store.open_pinned(LICENSE_URL, allowed_hosts={'raw.githubusercontent.com'}) as response:
            license_path.write_bytes(response.read())
    print('Prepared original Microsoft DEBUG.COM (pinned SHA-256 verified)')


if __name__ == '__main__':
    main()
