#!/bin/sh
# Build the Verilator model of the PDP-11 Am29xx machine.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
python3 "$SYSTEM/scripts/ucasm.py" "$SYSTEM/src/microcode/pdp11_uc.uc" "$SYSTEM/src/microcode/pdp11_uc.sv" >/dev/null
mkdir -p "$SYSTEM/work/obj"
verilator --cc --exe --build -O2 \
    -I"$SYSTEM/src" -I"$SYSTEM/src/microcode" -j 4 --assert --trace-fst --trace-depth 2 \
    -Wno-UNOPTFLAT -Wno-PINCONNECTEMPTY -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module pdp11_am29xx --Mdir "$SYSTEM/work/obj" \
    "$SYSTEM/src/microcode/pdp11_uc.sv" \
    "$SYSTEM/src/pdp11_memory.sv" \
    "$SYSTEM/src/pdp11_io.sv" \
    "$SYSTEM/src/pdp11_ke11.sv" \
    "$SYSTEM/src/pdp11_dc11.sv" \
    "$SYSTEM/src/pdp11_tc11.sv" \
    "$SYSTEM/src/pdp11_kt11.sv" \
    "$SYSTEM/src/pdp11_disk.sv" \
    "$SYSTEM/src/pdp11_datapath.sv" \
    "$SYSTEM/src/pdp11_microseq.sv" \
    "$SYSTEM/src/pdp11_am29xx.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901.sv" \
    "$ROOT/design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv" \
    "$ROOT/design/amd_am29xx/amd_am2910/src/amd_am2910.sv" \
    "$SYSTEM/tb/sim_main.cpp" > "$SYSTEM/work/build.log" 2>&1 || {
      tail -40 "$SYSTEM/work/build.log"; exit 1; }
echo "built $SYSTEM/work/obj/Vpdp11_am29xx"
