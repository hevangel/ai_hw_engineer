#!/bin/sh
# Fetch the pinned IBM AT REV1 BIOS from the shared software store into this
# system's ignored work folder. Prints the ROM path.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SYS_DIR=$(dirname "$SCRIPT_DIR")
REPO_DIR=$(CDPATH= cd -- "$SYS_DIR/../.." && pwd)
WORK_DIR=${IBM_PC_AT_WORK_DIR:-$SYS_DIR/work}
CACHED=$(python3 "$REPO_DIR/software/store.py" ensure ibm_5170_bios_rev1 >&2 && \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); from software import store; print(store.ensure("ibm_5170_bios_rev1"))' "$REPO_DIR")
mkdir -p "$WORK_DIR/software"
cp "$CACHED" "$WORK_DIR/software/atbios.bin"
printf '%s  %s\n' 74e7b36b4ec0adc5ac3277a887579996c1d2aa755b9892ef3afe7485c10ce04f \
    "$WORK_DIR/software/atbios.bin" | sha256sum -c - >&2
echo "$WORK_DIR/software/atbios.bin"
