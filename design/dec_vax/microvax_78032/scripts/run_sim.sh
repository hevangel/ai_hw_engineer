#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[microvax_78032] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_78032 \
    -Mdir design/dec_vax/microvax_78032/work/obj_dir \
    -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ \
    -O3 "${SRC_FILES[@]}" design/dec_vax/microvax_78032/tb/tb_dec_78032.sv
echo "[microvax_78032] Running SIMH /usr/bin/vax vs Verilator differential suites (A/B/C/D)..."
python3 "$DESIGN_DIR/tb/run_programs.py" --suite all --fuzz-count 200 --jobs 4
echo "[microvax_78032] Simulation PASSED."
