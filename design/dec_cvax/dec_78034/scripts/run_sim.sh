#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[dec_78034] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_78034 \
    -Mdir design/dec_cvax/dec_78034/work/obj_dir \
    -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ \
    -O3 "${SRC_FILES[@]}" design/dec_cvax/dec_78034/tb/tb_dec_78034.sv
echo "[dec_78034] Running SIMH /usr/bin/vax (KA655) vs Verilator differential suites (A/B/C/D)..."
python3 "$DESIGN_DIR/tb/run_programs.py" --suite all --fuzz-count 200 --jobs 4
echo "[dec_78034] Simulation PASSED."
