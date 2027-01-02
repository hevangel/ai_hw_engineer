#!/bin/sh
# Build the Verilator co-simulation libraries used by rom_run.py:
#   work/cosim/libegaw.so       gate array only   (--card rtl)
#   work/cosim/libegaw_card.so  full card: gate array + IBM EGA model + ATI ROM
#                               (--card full), ROM image from WORK/inputs/rom403.bin
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${EGAW_WORK_DIR:-$ROOT/work}
E=$ROOT/../../ibm_ega/src
VR=$(verilator --getenv VERILATOR_ROOT)
mkdir -p "$WORK/cosim"
link() {   # OBJDIR TOP CPP OUT
    g++ -O1 -shared -fPIC -std=c++17 -I"$1" -I"$VR/include" -I"$VR/include/vltstd" \
        "$3" "$1/V$2__ALL.a" "$1/libverilated.a" -o "$4" -lpthread
}
echo "== build gate-array co-simulation library"
O=$WORK/cosim/obj
verilator --cc --build -j 4 -CFLAGS -fPIC -CFLAGS -O1 --Mdir "$O" \
    --top-module ati_egaw_gate "$ROOT/src/ati_egaw_gate.sv" >"$WORK/cosim/build.log" 2>&1 || {
    tail -20 "$WORK/cosim/build.log"; exit 1; }
link "$O" ati_egaw_gate "$ROOT/tb/egaw_cosim.cpp" "$WORK/cosim/libegaw.so"
echo "PASS: $WORK/cosim/libegaw.so"

echo "== build full-card co-simulation library"
ROM=$WORK/inputs/rom403.bin
[ -f "$ROM" ] || { echo "FAIL: $ROM missing (run scripts/get_inputs.py $WORK)"; exit 1; }
od -An -v -tx1 "$ROM" | tr -s ' ' '\n' | sed '/^$/d' >"$WORK/cosim/rom403.hex"
O=$WORK/cosim/obj_card
verilator --cc --build -j 4 -O2 -CFLAGS -fPIC -CFLAGS -O2 --x-assign 0 --x-initial 0 \
    --Mdir "$O" --top-module ati_ega_wonder -GROM_FILE="\"$WORK/cosim/rom403.hex\"" \
    "$E/ega_plane_ram.sv" "$E/ega_rom.sv" "$E/ega_io_decode.sv" "$E/ega_ext_regs.sv" \
    "$E/ega_sequencer.sv" "$E/ega_crtc.sv" "$E/ega_graphics_ctrl.sv" \
    "$E/ega_display_fetch.sv" "$E/ega_attribute_ctrl.sv" "$E/ibm_ega.sv" \
    "$ROOT/src/ati_egaw_gate.sv" "$ROOT/src/ati_egaw_rom.sv" "$ROOT/src/ati_ega_wonder.sv" \
    >"$WORK/cosim/build_card.log" 2>&1 || { tail -20 "$WORK/cosim/build_card.log"; exit 1; }
link "$O" ati_ega_wonder "$ROOT/tb/egaw_card_cosim.cpp" "$WORK/cosim/libegaw_card.so"
echo "PASS: $WORK/cosim/libegaw_card.so"
