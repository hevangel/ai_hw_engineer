#!/bin/sh
# Build the p5_core benches and run, in parallel, the randomized fixtures
# (32-bit integer, ring 0/3 system with paging and exceptions, x87), the
# directed architecture program and the p5_fpu unit vectors. When given,
# replay a reference archive directory afterwards.
#   scripts/run_core.sh [ARCHIVE_DIR [plusargs...]]
# Environment: P5_CORE_SEEDS (default "1 2 3 4 5 6 7 8"), P5_CORE_COUNT (1500),
# P5_SYS_SEEDS ("11 12 13 14 15 16 17 18 19 20"), P5_X87_SEEDS ("1 2 3 4"),
# P5_FPU_VECTORS (20000), P5_JOBS (number of processors).
set -eu
cd "$(dirname "$0")/.."
mkdir -p work/fpu work/logs
JOBS=${P5_JOBS:-$(nproc)}
SRC="src/p5_code_read.sv src/p5_fetch.sv src/p5_x86_decode.sv src/p5_x86_alu.sv src/p5_mmu.sv src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv src/p5_core.sv"

# Build steps, independent of each other.
build() {
    log=work/logs/build-$1.log
    shift
    "$@" > "$log" 2>&1 || { cat "$log" >&2; return 1; }
}
# shellcheck disable=SC2086
build lint verilator --lint-only -Wall --top-module p5_core $SRC & p1=$!
# shellcheck disable=SC2086
build replay verilator --binary --timing -Wall -O3 -j "$JOBS" --top-module tb_replay --Mdir work/replay_core $SRC tb/tb_replay.sv & p2=$!
# shellcheck disable=SC2086
build arch verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -j "$JOBS" --top-module tb_arch --Mdir work/arch_obj $SRC tb/tb_arch.sv & p3=$!
build fpu verilator --binary -j "$JOBS" -Wno-fatal -Wno-lint -Wno-style --top-module tb_fpu -Mdir work/fpu/obj \
    src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv tb/tb_fpu.sv & p4=$!
for p in $p1 $p2 $p3 $p4; do wait "$p"; done
echo "lint and builds: PASS"

# One job per line: kind and seed. Every job has its own directory.
{
    echo "arch 0"
    echo "fpu ${P5_FPU_VECTORS:-20000}"
    echo "trans 4000"
    for s in ${P5_SYS_SEEDS:-11 12 13 14 15 16 17 18 19 20}; do echo "sys $s"; done
    for s in ${P5_X87_SEEDS:-1 2 3 4}; do echo "x87 $s"; done
    for s in ${P5_CORE_SEEDS:-1 2 3 4 5 6 7 8}; do echo "core32 $s"; done
} | xargs -P "$JOBS" -L 1 scripts/run_core_job.sh

if [ "$#" -gt 0 ]; then
    dir=$1
    shift
    work/replay_core/Vtb_replay "+dir=$dir" "$@"
fi
