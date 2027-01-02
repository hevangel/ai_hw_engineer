#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../pentium_pro"
mkdir -p work
. scripts/core_sources.sh
extra=(-DPENTIUM_II ../pentium_ii/src/p2_mmx_{alu,exec}.sv)
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_core "${extra[@]}" $src
JOBS=${JOBS:-2} bash scripts/build_core.sh p2 "${extra[@]}"
python ../pentium_ii/tb/core.py work/p2/lockstep
python ../pentium_ii/tb/faults.py work/p2/lockstep
