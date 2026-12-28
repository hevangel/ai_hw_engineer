#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[microvax_78132] Running SIMH /usr/bin/vax vs Verilator differential suite..."
python3 "$DESIGN_DIR/tb/simh_fpu_oracle.py"
echo "[microvax_78132] Simulation PASSED."
