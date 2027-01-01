#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
verilator --lint-only -Wall --top-module p2_mmx_exec src/p2_mmx_{alu,exec}.sv
bash scripts/run_formal.sh
bash scripts/prove_sep.sh
bash scripts/prove_rename.sh
bash scripts/run_coverage.sh
bash scripts/run_synth.sh
bash scripts/run_cache.sh
bash scripts/run_core.sh
bash scripts/run_reset.sh
cd ../pentium_pro
python tb/test_protection.py work/p2/lockstep --sl264
archive=()
if [[ -n "${FREEDOS_ZIP:-}" ]]; then archive=("$FREEDOS_ZIP"); fi
bash scripts/run_freedos.sh work/p2/lockstep "${archive[@]}"
bash scripts/run_freedos.sh --sl264 "${archive[@]}"
