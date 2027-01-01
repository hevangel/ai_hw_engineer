#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
verilator --lint-only -Wall src/p2_mmx_alu.sv
bash scripts/run_formal.sh
bash scripts/run_coverage.sh
bash scripts/run_synth.sh
