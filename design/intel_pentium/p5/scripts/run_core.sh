#!/bin/sh
# Build the p5_core replay bench, run the randomized fixtures (32-bit
# integer, ring 0/3 system with paging and exceptions, x87) and the p5_fpu
# unit vectors, all against Unicorn, and, when given, replay a reference
# archive directory.
#   scripts/run_core.sh [ARCHIVE_DIR [plusargs...]]
# Environment: P5_CORE_SEEDS (default "1 2 3 4 5 6 7 8"), P5_CORE_COUNT (1500),
# P5_SYS_SEEDS ("11 12 13 14 15 16 17 18 19 20"), P5_X87_SEEDS ("1 2 3 4"),
# P5_FPU_VECTORS (20000).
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
for seed in ${P5_SYS_SEEDS:-11 12 13 14 15 16 17 18 19 20}; do
    python3 -c "import sys; sys.path.insert(0, 'tb'); import test_core_sys as t; t.main(300, $seed, 'work/coresys')"
    out=$(work/replay_core/Vtb_replay +dir=work/coresys 2>&1) || { echo "system seed $seed failed"; echo "$out" | tail -5; exit 1; }
    echo "system seed $seed: $(echo "$out" | grep -E '^PASS')"
done
for seed in ${P5_X87_SEEDS:-1 2 3 4}; do
    python3 tb/test_core_x87.py 1500 "$seed" work/core_x87
    out=$(work/replay_core/Vtb_replay +dir=work/core_x87 2>&1) || { echo "x87 seed $seed failed"; echo "$out" | tail -5; exit 1; }
    echo "x87 seed $seed: $(echo "$out" | grep -E '^PASS')"
done
mkdir -p work/fpu
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --top-module tb_fpu -Mdir work/fpu/obj \
    src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv tb/tb_fpu.sv > work/fpu/build.log
python3 tb/test_fpu_unit.py "${P5_FPU_VECTORS:-20000}" 1 work/fpu/mixed.txt
work/fpu/obj/Vtb_fpu +vectors=work/fpu/mixed.txt | grep -E '^tb_fpu'
python3 tb/test_fpu_unit.py 4000 2 work/fpu/trans.txt trans
work/fpu/obj/Vtb_fpu +vectors=work/fpu/trans.txt | grep -E '^tb_fpu'
if [ "$#" -gt 0 ]; then
    dir=$1
    shift
    work/replay_core/Vtb_replay "+dir=$dir" "$@"
fi
