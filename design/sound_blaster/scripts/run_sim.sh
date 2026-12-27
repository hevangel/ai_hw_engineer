#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM2_DIR="$DESIGN_DIR/../yamaha_ym3812"
YM3_DIR="$DESIGN_DIR/../yamaha_ymf262"
SAA_DIR="$DESIGN_DIR/../philips_saa1099"
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

SRCS="$YM2_DIR/src/ym3812_tables_pkg.sv $YM2_DIR/src/ym3812_dac_enc.sv $YM2_DIR/src/yamaha_ym3812.sv $YM3_DIR/src/yamaha_ymf262.sv $SAA_DIR/src/philips_saa1099.sv $DESIGN_DIR/src/sb_dsp.sv $DESIGN_DIR/src/sb_mixer.sv $DESIGN_DIR/src/sound_blaster.sv"

for mode in 0 1 2 3; do
    echo "=== [sound_blaster] Lint & Sim CARD_MODE=$mode ==="
    verilator --lint-only -Wall -GCARD_MODE=$mode --top-module sound_blaster $SRCS
    verilator --cc --exe --build -O2 -Wall -GCARD_MODE=$mode --top-module sound_blaster -j 4 \
        --Mdir "$WORK_DIR/obj_m$mode" -o tb_sb_m$mode \
        $SRCS "$DESIGN_DIR/tb/tb_sound_blaster.cpp" > "$WORK_DIR/build_m$mode.log" 2>&1
    "$WORK_DIR/obj_m$mode/tb_sb_m$mode" "$mode"
done
echo "TEST PASSED: sound_blaster (all 4 profiles: SB 1.0+C/MS, SB 2.0, SB Pro 2, SB 16)"
