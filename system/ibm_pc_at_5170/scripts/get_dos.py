#!/usr/bin/env python3
"""Materialize pinned original IBM PC DOS 3.00 Disk 1 image (360 KiB) from the shared store.

Writes $IBM_PC_AT_WORK_DIR/software/pcdos300.img (or system/ibm_pc_at_5170/work/software/pcdos300.img)
and prints its path. Downloaded and converted bytes stay in ignored work/.
"""
import hashlib
import os
from pathlib import Path
import sys

SYS_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = SYS_DIR.parents[1]
WORK_DIR = Path(os.environ.get('IBM_PC_AT_WORK_DIR', SYS_DIR / 'work'))
DEST = WORK_DIR / 'software'
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from software import store


def main():
    out = store.materialize('ibm_pcdos_300_disk1', DEST / 'pcdos300.img')
    data = out.read_bytes()
    sys.stderr.write(f'PCDOS300 {out} ({len(data)} bytes, sha256={hashlib.sha256(data).hexdigest()})\n')
    print(out)


if __name__ == '__main__':
    main()
