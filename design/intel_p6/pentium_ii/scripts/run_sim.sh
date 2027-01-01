#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
verilator --cc --exe --build -Wall -j 2 --Mdir work/mmx -CFLAGS "-std=c++20 -mmmx" \
    src/p2_mmx_alu.sv tb/mmx.cpp >work/build.log 2>&1 || { tail -25 work/build.log; exit 1; }
work/mmx/Vp2_mmx_alu "$@"
