#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
CPU_SRC="$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv $ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv $ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv"
BOARD="$ROOT/system/scelbi_8b/src/scelbi_8b.sv"

python3 "$SYSTEM/scripts/prepare_8h_image.py" diag "$SYSTEM/build/diag_p01.hex" --page 01
python3 "$SYSTEM/scripts/prepare_8h_image.py" diag "$SYSTEM/build/diag_p0f.hex" --page 0F
python3 "$SYSTEM/scripts/prepare_8h_image.py" diag "$SYSTEM/build/diag_p10.hex" --page 10
python3 "$SYSTEM/scripts/prepare_8h_image.py" flash "$SYSTEM/build/flash.hex"

build_tb() {
    # $1 = tb name, $2 = build dir suffix
    verilator --binary --timing -Wno-fatal --top-module "$1" \
        --Mdir "$SYSTEM/build/obj_$2" $CPU_SRC "$BOARD" "$SYSTEM/tb/$1.sv" \
        >"$SYSTEM/build/$2_build.log" 2>&1
}

build_tb tb_8h_diag diag
"$SYSTEM/build/obj_diag/Vtb_8h_diag" "+image=$SYSTEM/build/diag_p01.hex" "+expect=pass" "+page=1"
"$SYSTEM/build/obj_diag/Vtb_8h_diag" "+image=$SYSTEM/build/diag_p0f.hex" "+expect=pass" "+page=15"
"$SYSTEM/build/obj_diag/Vtb_8h_diag" "+image=$SYSTEM/build/diag_p10.hex" "+expect=fail" "+page=16"

build_tb tb_8h_flash flash
"$SYSTEM/build/obj_flash/Vtb_8h_flash" "+image=$SYSTEM/build/flash.hex"

build_tb tb_8h_mem mem
"$SYSTEM/build/obj_mem/Vtb_8h_mem"
echo "SCELBI 8H RTL regressions passed"
