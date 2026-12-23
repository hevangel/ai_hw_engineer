#!/usr/bin/env python3
"""Materialize pinned original IBM AT REV1 ROM from the shared software store."""
import hashlib
import json
from pathlib import Path
import sys

from work_paths import get_work_root

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[1]
WORK_ROOT = get_work_root(ROOT)
DEST = WORK_ROOT / 'software'
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store


def main():
    catalog = store.load_catalog()
    entry = catalog['ibm_5170_bios_rev1']
    out = store.materialize('ibm_5170_bios_rev1', DEST / 'atbios.bin', catalog=catalog)
    data = out.read_bytes()
    (DEST / 'manifest.json').write_text(json.dumps({
        'url': entry['url'],
        'archive_sha256': entry['hash'],
        'rom_sha256': hashlib.sha256(data).hexdigest(),
        'rom_bytes': len(data),
        'scope': 'Independent CPU trace through flags/register tests and ROM-checksum success; no full POST/boot claim',
    }, indent=2) + '\n')
    print('PASS: pinned original IBM AT BIOS archive and ROM integrity')


if __name__ == '__main__':
    main()
