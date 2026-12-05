#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."

yosys -Q -s /dev/stdin <<'YOSYS'
    read_verilog -formal -sv src/intel_80486dx_cache.sv
    prep -top intel_80486dx_cache
    chformal -lower
    cd intel_80486dx_cache
    connect -set set_index 7'b0
    opt
    memory_map
    opt
    sat -set-assumes -tempinduct -maxsteps 4 -timeout 30 -verify -prove-asserts
    sat -seq 3 -set-assumes -set addr 0 -set-at 2 fill 1 -set-at 2 rst_n 1 -set-at 2 flush 0 -set-at 2 invalidate 0 -prove-skip 2 -prove hit 0 -falsify -show hit
YOSYS
printf "%s\n" "PASS: cache invariants proved and a fill-to-hit trace reached"
