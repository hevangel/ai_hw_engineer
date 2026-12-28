#!/bin/sh
# Lint the PDP-10 Am29xx system with Verilator's strict warning set.
# UNOPTFLAT: the Y -> shift -> D path exists in the netlist because the
# slices mux Y between the A latch and F; every shift selects the A-latch
# destination, so the path is never combinational at run time.
# UNUSEDPARAM: pdp10_defs.svh is included per module.
# PINCONNECTEMPTY: unused Am2901/Am2910 status pins are left open.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
python3 "$SYSTEM/scripts/ucasm.py" "$SYSTEM/src/microcode/pdp10_uc.uc" "$SYSTEM/src/microcode/pdp10_uc.sv" >/dev/null
verilator --lint-only -Wall -I"$SYSTEM/src" -I"$SYSTEM/src/microcode" \
    -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY -Wno-UNOPTFLAT -Wno-UNUSEDPARAM \
    --top-module pdp10_am29xx \
    "$SYSTEM/src/microcode/pdp10_uc.sv" \
    "$SYSTEM/src/pdp10_memory.sv" \
    "$SYSTEM/src/pdp10_rp10.sv" \
    "$SYSTEM/src/pdp10_td10.sv" \
    "$SYSTEM/src/pdp10_io.sv" \
    "$SYSTEM/src/pdp10_datapath.sv" \
    "$SYSTEM/src/pdp10_microseq.sv" \
    "$SYSTEM/src/pdp10_am29xx.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv" \
    "$ROOT/design/amd_am29xx/amd_am2910/src/amd_am2910.sv"
echo "lint clean"
