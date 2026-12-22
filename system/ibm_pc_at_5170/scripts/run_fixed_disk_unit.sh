#!/bin/sh
# Unit test for the AT fixed-disk adapter (src/at_fixed_disk.sv).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SYS_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=${IBM_PC_AT_WORK_DIR:-$SYS_DIR/work}/fixed_disk_unit
mkdir -p "$WORK_DIR/obj"

echo "== lint: at_fixed_disk"
verilator --lint-only -Wall -Wno-SYNCASYNCNET --timescale-override 1ns/1ps \
    --top-module at_fixed_disk "$SYS_DIR/src/at_fixed_disk.sv"

echo "== build: test_fixed_disk"
verilator --cc --exe --build -j 4 -O3 -Wall -Wno-SYNCASYNCNET --timescale-override 1ns/1ps \
    --top-module at_fixed_disk --Mdir "$WORK_DIR/obj" \
    "$SYS_DIR/src/at_fixed_disk.sv" "$SYS_DIR/tb/test_fixed_disk.cpp" \
    > "$WORK_DIR/build.log" 2>&1 || { cat "$WORK_DIR/build.log" >&2; exit 1; }

echo "== run: test_fixed_disk"
exec "$WORK_DIR/obj/Vat_fixed_disk"
