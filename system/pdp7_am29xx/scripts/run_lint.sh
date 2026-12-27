#!/bin/sh
# Lint the PDP-7 Am29xx system with Verilator's strict warning set.
# UNOPTFLAT: the Y -> shift -> D path exists in the netlist because the
# slices mux Y between the A latch and F; every shift selects the A-latch
# destination, so the path is never combinational at run time.
# UNUSEDPARAM: pdp7_defs.svh is included per module.
# PINCONNECTEMPTY: unused Am2901/Am2910 status pins are left open.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
python3 "$SYSTEM/scripts/ucasm.py" "$SYSTEM/src/microcode/pdp7_uc.uc" "$SYSTEM/src/microcode/pdp7_uc.sv" >/dev/null
verilator --lint-only -Wall -I"$SYSTEM/src" \
    -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY -Wno-UNOPTFLAT -Wno-UNUSEDPARAM \
    --top-module pdp7_am29xx \
    "$SYSTEM/src/microcode/pdp7_uc.sv" \
    "$SYSTEM/src/pdp7_memory.sv" \
    "$SYSTEM/src/pdp7_io.sv" \
    "$SYSTEM/src/pdp7_drm.sv" "$SYSTEM/src/pdp7_lpt.sv" "$SYSTEM/src/pdp7_dt.sv" \
    "$SYSTEM/src/pdp7_dpy.sv" \
    "$SYSTEM/src/pdp7_datapath.sv" \
    "$SYSTEM/src/pdp7_microseq.sv" \
    "$SYSTEM/src/pdp7_am29xx.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv" \
    "$ROOT/design/amd_am29xx/amd_am2910/src/amd_am2910.sv"
echo "lint clean"
