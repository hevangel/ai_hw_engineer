#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78134] Running SIMH /usr/bin/vax vs Verilator differential suite..."
python3 "$DESIGN_DIR/tb/simh_cfpa_oracle.py"
echo "[dec_78134] Simulation PASSED."
