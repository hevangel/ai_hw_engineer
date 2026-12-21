#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM2_DIR="$DESIGN_DIR/../yamaha_ym3812"
YM3_DIR="$DESIGN_DIR/../yamaha_ymf262"
SAA_DIR="$DESIGN_DIR/../philips_saa1099"
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [sound_blaster] Running Yosys synthesis (SB 16 default profile) ==="
yosys -p "read_verilog -sv $YM2_DIR/src/ym3812_tables_pkg.sv $YM2_DIR/src/ym3812_dac_enc.sv $YM2_DIR/src/yamaha_ym3812.sv $YM3_DIR/src/yamaha_ymf262.sv $SAA_DIR/src/philips_saa1099.sv $DESIGN_DIR/src/sb_dsp.sv $DESIGN_DIR/src/sb_mixer.sv $DESIGN_DIR/src/sound_blaster.sv; synth -top sound_blaster; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 25 "$WORK_DIR/synth.log"
