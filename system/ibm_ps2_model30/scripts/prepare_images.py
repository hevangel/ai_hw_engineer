#!/usr/bin/env python3
"""Materialize authentic Model 30 ROM/media from the shared software store."""
import json
from pathlib import Path
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parents[1]
DEST = ROOT / 'work/reference'
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store

ARTIFACT_OUTPUTS = [
    ('ibm_ps2_m30_bios', 'bios.bin'),
    ('ibm_ps2_m30_starter', 'starter.img'),
    ('ibm_pcdos_330_720k_disk1', 'pcdos330.img'),
]


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    catalog = store.load_catalog()
    manifest = []
    for artifact_id, output in ARTIFACT_OUTPUTS:
        dest = store.materialize(artifact_id, DEST / output, catalog=catalog)
        manifest.append(store.manifest_entry(artifact_id, dest, catalog=catalog))
    shutil.copyfile(DEST / 'pcdos330.img', DEST / 'boot.img')
    # Blank unformatted 720 KiB decoded media. Original DOS FORMAT initializes it.
    if not (DEST / 'workdisk.img').exists():
        (DEST / 'workdisk.img').write_bytes(bytes([0xf6]) * 737280)
    (DEST / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print('PASS: Model 30 original socket ROMs, Starter Disk and PC DOS 3.30 integrity/conversion')


if __name__ == '__main__':
    main()
