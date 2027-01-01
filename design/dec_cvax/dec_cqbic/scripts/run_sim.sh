#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[dec_cqbic] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_cqbic \
    -Mdir design/dec_cvax/dec_cqbic/work/obj_dir \
    -Wno-BLKSEQ -O3 "${SRC_FILES[@]}" design/dec_cvax/dec_cqbic/tb/tb_dec_cqbic.sv
echo "[dec_cqbic] Running SIMH /usr/bin/vax KA655 differential comparison..."
python3 "$DESIGN_DIR/tb/simh_cqbic_oracle.py"
echo "[dec_cqbic] Simulation PASSED."
