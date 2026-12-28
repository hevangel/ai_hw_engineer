#!/bin/sh
# Build the p5_cpu benches and run, in parallel, the randomized fixtures
# (32-bit integer, ring 0/3 system with paging and exceptions, x87, and the
# U and V pipes and the FPU pipeline with hot caches), each in several bus and cache modes, the
# directed programs (tb/test_core_arch.py, tb/test_core_system.py) and the
# p5_fpu unit vectors from Unicorn and from an Intel processor, and p5_fpu
# against itself, pipelined and not (tb/tb_fpu_pipe.sv). When given,
# replay a reference archive directory afterwards.
#   scripts/run_core.sh [ARCHIVE_DIR [plusargs...]]
# Environment: P5_CORE_SEEDS (default "1 2 3 4 5 6 7 8"), P5_CORE_COUNT (1500),
# P5_PIPE_SEEDS (default as P5_CORE_SEEDS), P5_SYS_SEEDS ("11 12 13 14 15 16 17 18 19 20"), P5_X87_SEEDS ("1 2 3 4"),
# P5_FPIPE_SEEDS ("1 2 3 4 5 6 7 8"), P5_X87_PIPE_SEEDS ("1 2 3 4"),
# P5_FPU_VECTORS (20000), P5_JOBS (number of processors).
set -eu
cd "$(dirname "$0")/.."
mkdir -p work/fpu work/logs
JOBS=${P5_JOBS:-$(nproc)}
. scripts/core_sources.sh
SRC=$P5_CPU_SRC
# With the decoder, which says what the FPU pipeline may take
FPU="src/p5_pkg.sv src/p5_uop.sv src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv"
# Optimized C++: about ten times faster than the default.
FAST='OPT_FAST="-O2 -march=native" OPT_GLOBAL=-O2'

# Build steps, independent of each other.
build() {
    log=work/logs/build-$1.log
    shift
    "$@" > "$log" 2>&1 || { cat "$log" >&2; return 1; }
}
# shellcheck disable=SC2086
build lint verilator --lint-only -Wall --top-module p5_cpu $SRC & p1=$!
# shellcheck disable=SC2086
build replay verilator --binary --timing -Wno-lint -Wno-style -Wno-BLKSEQ -O3 -j "$JOBS" -Itb --x-assign fast --x-initial fast -MAKEFLAGS "$FAST" \
    --top-module tb_replay --Mdir work/replay_core $SRC tb/p5_bus_model.sv tb/tb_replay.sv & p2=$!
# shellcheck disable=SC2086
build arch verilator --binary --timing -Wno-lint -Wno-style -Wno-BLKSEQ -j "$JOBS" -Itb --top-module tb_arch --Mdir work/arch_obj $SRC \
    tb/p5_bus_model.sv tb/tb_arch.sv & p3=$!
# shellcheck disable=SC2086
build fpu verilator --binary -j "$JOBS" -Wno-fatal -Wno-lint -Wno-style --top-module tb_fpu -Mdir work/fpu/obj \
    $FPU tb/tb_fpu.sv & p4=$!
# The part with a local APIC
# shellcheck disable=SC2086
build lint-apic verilator --lint-only -Wall -GAPIC=1 --top-module p5_cpu $SRC & p5=$!
# shellcheck disable=SC2086
build apic verilator --binary --timing -Wno-lint -Wno-style -Wno-BLKSEQ -j "$JOBS" -Itb -GAPIC=1 --top-module tb_arch --Mdir work/apic_obj $SRC \
    tb/p5_bus_model.sv tb/tb_arch.sv & p6=$!
# shellcheck disable=SC2086
build fpu-p5 verilator --binary -j "$JOBS" -Wno-fatal -Wno-lint -Wno-style -GREF=0 --top-module tb_fpu -Mdir work/fpu/obj_p5 \
    $FPU tb/tb_fpu.sv & p7=$!
# shellcheck disable=SC2086
build fpu-pipe verilator --binary -j "$JOBS" -Wno-fatal -Wno-lint -Wno-style -O3 -CFLAGS -O2 --top-module tb_fpu_pipe -Mdir work/fpu/obj_pipe \
    $FPU tb/tb_fpu_pipe.sv & p8=$!
for p in $p1 $p2 $p3 $p4 $p5 $p6 $p7 $p8; do wait "$p"; done
echo "lint and builds: PASS"

# One job per line: kind and seed. Every job has its own directory.
{
    for k in arch events debug vm fpu fpuirq fpclk cache tlb apic x87hw; do echo "$k 0"; done
    echo "x87ref ${P5_FPU_VECTORS:-20000}"
    echo "trans 4000"
    for s in ${P5_SYS_SEEDS:-11 12 13 14 15 16 17 18 19 20}; do echo "sys $s"; done
    for s in ${P5_X87_SEEDS:-1 2 3 4}; do echo "x87 $s"; done
    for s in ${P5_RESUME_SEEDS:-1 2 3 4}; do echo "resume $s"; done
    for s in ${P5_PIPE_SEEDS:-1 2 3 4 5 6 7 8}; do echo "pipe $s"; done
    for s in ${P5_FPIPE_SEEDS:-1 2 3 4 5 6 7 8}; do echo "fpipe $s"; done
    for s in ${P5_X87_PIPE_SEEDS:-1 2 3 4}; do echo "x87pipe $s"; done
    for s in ${P5_CORE_SEEDS:-1 2 3 4 5 6 7 8}; do echo "core32 $s"; done
} | xargs -P "$JOBS" -L 1 scripts/run_core_job.sh

if [ "$#" -gt 0 ]; then
    dir=$1
    shift
    work/replay_core/Vtb_replay "+dir=$dir" "$@"
fi
