#!/bin/sh
# Build the p5_core replay bench, run the randomized 32-bit fixtures and,
# when given, replay a reference archive directory.
#   scripts/run_core.sh [ARCHIVE_DIR [plusargs...]]
# Environment: P5_CORE_SEEDS (default "1 2 3 4 5 6 7 8"), P5_CORE_COUNT (1500).
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
set_sources="src/p5_code_read.sv src/p5_fetch.sv src/p5_x86_decode.sv src/p5_x86_alu.sv src/p5_mmu.sv src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv src/p5_core.sv"
# shellcheck disable=SC2086
verilator --lint-only -Wall --top-module p5_core $set_sources
# shellcheck disable=SC2086
verilator --binary --timing -Wall -O3 -j 4 --top-module tb_replay --Mdir work/replay_core \
    $set_sources tb/tb_replay.sv
for seed in ${P5_CORE_SEEDS:-1 2 3 4 5 6 7 8}; do
    python3 tb/test_core32.py "${P5_CORE_COUNT:-1500}" "$seed"
    out=$(work/replay_core/Vtb_replay +dir=work/core32 2>&1) || { echo "seed $seed failed"; echo "$out" | tail -5; exit 1; }
    echo "seed $seed: $(echo "$out" | grep -E '^PASS')"
done
if [ "$#" -gt 0 ]; then
    dir=$1
    shift
    work/replay_core/Vtb_replay "+dir=$dir" "$@"
fi
