#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[dec_ssc] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_ssc \
    -Mdir design/dec_cvax/dec_ssc/work/obj_dir \
    -Wno-BLKSEQ -O3 "${SRC_FILES[@]}" design/dec_cvax/dec_ssc/tb/tb_dec_ssc.sv
echo "[dec_ssc] Running SIMH /usr/bin/vax KA655 differential comparison..."
python3 "$DESIGN_DIR/tb/simh_ssc_oracle.py"
echo "[dec_ssc] Simulation PASSED."
