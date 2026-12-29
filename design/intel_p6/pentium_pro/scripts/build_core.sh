#!/usr/bin/env bash
# Builds the lockstep bench: build_core.sh DIRECTORY [Verilator options, for example -GBP=0]
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$1; shift
u=$(python -c "import os, unicorn; print(os.path.dirname(unicorn.__file__))")
src="src/p6_pkg.sv src/p6_alu.sv src/p6_div.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv src/p6_port0.sv src/p6_port1.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv src/p6_mob.sv
     src/p6_bpu.sv src/p6_len.sv src/p6_predec.sv src/p6_ucode_pkg.sv src/p6_xlat.sv src/p6_urom.sv src/p6_fill.sv src/p6_decode.sv src/p6_icache.sv src/p6_fetch.sv src/p6_front.sv src/p6_tlb.sv src/p6_mmu.sv ../../intel_pentium/p5/src/p5_fpu_trans.sv ../../intel_pentium/p5/src/p5_fpu.sv src/p6_math.sv src/p6_msr.sv src/p6_sys.sv src/p6_l2.sv src/p6_bus.sv src/p6_core.sv"
verilator --cc --exe --build -j "${JOBS:-4}" -O3 --x-assign fast --output-split 8000 -Wno-fatal -Wno-lint -Wno-style --top-module tb_core --Mdir "work/$dir" -o lockstep \
    -CFLAGS "-std=c++20 -O2 -I$u/include" -LDFLAGS "-L$u/lib -l:libunicorn.a -lpthread -lm" -MAKEFLAGS "OPT_FAST=-O1" "$@" \
    $src tb/tb_core.sv tb/lockstep.cpp > "work/build_$dir.log" 2>&1 || { grep -A5 "%Error\|error:\|undefined" "work/build_$dir.log" | head -40; exit 1; }
