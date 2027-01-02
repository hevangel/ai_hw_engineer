#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[dec_dc509] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_dc509 \
    -Mdir design/dec_cvax/dec_dc509/work/obj_dir \
    -Wno-BLKSEQ -O3 "${SRC_FILES[@]}" design/dec_cvax/dec_dc509/tb/tb_dec_dc509.sv
echo "[dec_dc509] Running cycle-exact Python oracle comparison..."
python3 "$DESIGN_DIR/tb/dc509_oracle.py"
echo "[dec_dc509] Simulation PASSED."
