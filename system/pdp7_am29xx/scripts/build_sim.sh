#!/bin/sh
# Build the Verilator model of the PDP-7 Am29xx machine.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
python3 "$SYSTEM/scripts/ucasm.py" "$SYSTEM/src/microcode/pdp7_uc.uc" "$SYSTEM/src/microcode/pdp7_uc.sv" >/dev/null
mkdir -p "$SYSTEM/work/obj"
verilator --cc --exe --build -O2 \
    -I"$SYSTEM/src" -j 4 --assert --trace-fst --trace-depth 2 \
    -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module pdp7_am29xx --Mdir "$SYSTEM/work/obj" \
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
    "$ROOT/design/amd_am29xx/amd_am2910/src/amd_am2910.sv" \
    "$SYSTEM/tb/sim_main.cpp" > "$SYSTEM/work/build.log" 2>&1 || {
      tail -40 "$SYSTEM/work/build.log"; exit 1; }
echo "built $SYSTEM/work/obj/Vpdp7_am29xx"
