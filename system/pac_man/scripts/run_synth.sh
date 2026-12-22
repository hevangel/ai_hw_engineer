#!/bin/sh
# Yosys synthesis check for the Pac-Man board logic and its Z80 core. The
// pac_man_memory storage model is an external interface (blackbox).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work/synth"
yosys -Q -l "$SYSTEM/work/synth/pac_man.log" -p "read_verilog -sv \
    $ROOT/design/zilog_z80/src/zilog_z80_alu.sv \
    $ROOT/design/zilog_z80/src/zilog_z80.sv \
    $SYSTEM/src/pac_man.sv \
    $SYSTEM/src/pac_man_video.sv \
    $SYSTEM/src/pac_man_wsg.sv \
    $SYSTEM/src/pac_man_io.sv; \
    read_verilog -lib -sv $SYSTEM/synth/pac_man_memory_stub.v; \
    hierarchy -check -top pac_man; synth -noabc -top pac_man; \
    abc -script +strash,map; check -assert; stat"
echo "Synthesis OK (log: $SYSTEM/work/synth/pac_man.log)"
