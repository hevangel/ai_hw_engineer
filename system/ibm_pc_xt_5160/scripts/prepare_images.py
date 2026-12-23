#!/usr/bin/env python3
"""Materialize pinned XT firmware/media from the shared software store. Never overwrite harddisk.img."""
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
    ('ibm_5160_bios_rev1', 'bios.bin'),
    ('ibm_basic_110', 'basic.bin'),
    ('ibm_xebec_1982', 'hdrom.bin'),
    ('ibm_cga_rom', 'cga.bin'),
    ('ibm_pcdos_200_disk1', 'pcdos200.img'),
    ('ibm_pcdos_200_disk2', 'tools200.img'),
]


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    catalog = store.load_catalog()
    manifest = []
    for artifact_id, output in ARTIFACT_OUTPUTS:
        dest = store.materialize(artifact_id, DEST / output, catalog=catalog)
        manifest.append(store.manifest_entry(artifact_id, dest, catalog=catalog))
    (DEST / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    disk = ROOT / 'work/harddisk.img'
    if not disk.exists():
        disk.write_bytes(bytes(10653696))
    if disk.stat().st_size != 10653696:
        raise ValueError('persistent hard disk must be 306/4/17: 10653696 bytes')
    from create_disk import main as create_disk
    create_disk()
    print('PASS pinned XT BIOS/BASIC/Xebec/CGA and original PC DOS 2.00; persistent 10 MB disk retained')


if __name__ == '__main__':
    main()
