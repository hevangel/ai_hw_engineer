#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
verilator --cc --exe --build -Wall -j 2 --Mdir work/mmx -CFLAGS "-std=c++20 -mmmx" \
    src/p2_mmx_alu.sv tb/mmx.cpp >work/build.log 2>&1 || { tail -25 work/build.log; exit 1; }
work/mmx/Vp2_mmx_alu "$@"
verilator --cc --exe --build -Wall -j 2 --output-split 0 --Mdir work/exec \
    -CFLAGS "-std=c++20 -mmmx" --top-module p2_mmx_exec src/p2_mmx_{alu,exec}.sv \
    tb/exec.cpp >work/exec-build.log 2>&1 || { tail -25 work/exec-build.log; exit 1; }
work/exec/Vp2_mmx_exec
