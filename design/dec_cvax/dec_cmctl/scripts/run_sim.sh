#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
mkdir -p "$DESIGN_DIR/work"
echo "[dec_cmctl] Building Verilator simulation binary..."
run_eda verilator --binary -j 0 --top-module tb_dec_cmctl \
    -Mdir design/dec_cvax/dec_cmctl/work/obj_dir \
    -Wno-BLKSEQ -O3 "${SRC_FILES[@]}" design/dec_cvax/dec_cmctl/tb/tb_dec_cmctl.sv
echo "[dec_cmctl] Running SIMH (16m/64m) + Python ECC oracle comparison..."
python3 "$DESIGN_DIR/tb/simh_cmctl_oracle.py"
echo "[dec_cmctl] Simulation PASSED."
