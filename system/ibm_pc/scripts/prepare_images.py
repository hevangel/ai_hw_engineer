#!/usr/bin/env python3
"""Materialize pinned original IBM 5150 artifacts from the shared software store."""
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[1]
DEST = ROOT / 'work/reference'
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store

ARTIFACT_OUTPUTS = [
    ('ibm_5150_bios_rev1', 'bios.bin'),
    ('ibm_basic_100', 'basic.bin'),
    ('ibm_cga_rom', 'cga.bin'),
    ('ibm_pcdos_100', 'pcdos100.img'),
]


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    catalog = store.load_catalog()
    manifest = []
    for artifact_id, output in ARTIFACT_OUTPUTS:
        dest = store.materialize(artifact_id, DEST / output, catalog=catalog)
        manifest.append(store.manifest_entry(artifact_id, dest, catalog=catalog))
    (DEST / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    # New writable data disk, using the independently archived PC160K FAT12
    # geometry: sector 0 reserved, two one-sector FATs, 64 root entries.
    blank = bytearray([0xf6]) * 163840
    blank[:7 * 512] = bytes(7 * 512)
    blank[512:515] = blank[1024:1027] = bytes([0xfe, 0xff, 0xff])
    (DEST / 'workdisk.img').write_bytes(blank)
    print('PASS: original IBM BIOS/BASIC/CGA and PC DOS 1.00 archive integrity and conversion')


if __name__ == '__main__':
    main()
