#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
verilator --lint-only -Wall --top-module p2_mmx_exec src/p2_mmx_{alu,exec}.sv
bash scripts/run_formal.sh
bash scripts/run_coverage.sh
bash scripts/run_synth.sh
