#!/bin/sh
# Build the Verilator model of the PDP-10 Am29xx machine into work/obj
# (PDP10_OBJ names another directory).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
OBJ=${PDP10_OBJ:-$SYSTEM/work/obj}
python3 "$SYSTEM/scripts/ucasm.py" "$SYSTEM/src/microcode/pdp10_uc.uc" "$SYSTEM/src/microcode/pdp10_uc.sv" >/dev/null
mkdir -p "$OBJ"
verilator --cc --exe --build -O2 \
    -I"$SYSTEM/src" -I"$SYSTEM/src/microcode" -j 4 --assert --trace-fst --trace-depth 2 \
    -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module pdp10_am29xx --Mdir "$OBJ" \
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
    "$ROOT/design/amd_am29xx/amd_am2910/src/amd_am2910.sv" \
    "$SYSTEM/tb/sim_main.cpp" > "$OBJ.build.log" 2>&1 || {
      tail -40 "$OBJ.build.log"; exit 1; }
echo "built $OBJ/Vpdp10_am29xx"
