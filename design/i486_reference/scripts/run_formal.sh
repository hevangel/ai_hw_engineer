#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."

yosys -Q -s /dev/stdin <<'YOSYS'
    read_verilog -formal -sv src/i486_reference_cache.sv
    prep -top i486_reference_cache
    chformal -lower
    cd i486_reference_cache
    connect -set set_index 7'b0
    opt
    memory_map
    opt
    sat -set-assumes -tempinduct -maxsteps 4 -timeout 30 -verify -prove-asserts
    sat -seq 3 -set-assumes -set addr 0 -set-at 2 fill 1 -set-at 2 rst_n 1 -set-at 2 flush 0 -set-at 2 invalidate 0 -prove-skip 2 -prove hit 0 -falsify -show hit
YOSYS
printf "%s\n" "PASS: cache invariants proved and a fill-to-hit trace reached"

# Prove the transport with the array lookup outputs abstracted.
yosys -Q -s /dev/stdin <<'YOSYS'
    read_verilog -sv src/i486_reference_cache.sv
    read_verilog -formal -D FORMAL_CONTROLLER -sv src/i486_reference_cache_controller.sv
    prep -top i486_reference_cache_controller
    cd i486_reference_cache_controller
    delete t:i486_reference_cache
    setundef -undriven -anyseq
    chformal -lower
    memory_map
    opt
    sat -set-assumes -seq 8 -timeout 30 -verify -prove-asserts
    sat -seq 8 -set-assumes -prove array_fill 0 -falsify -show array_fill
YOSYS
printf '%s\n' "PASS: controller transport checks and fill cover"

yosys -Q -s /dev/stdin <<'YOSYS'
    read_verilog -formal -D FORMAL_BUS32 -sv src/i486_reference_bus32.sv
    prep -top i486_reference_bus32
    chformal -lower
    sat -set-assumes -seq 8 -timeout 30 -verify -prove-asserts
    sat -set-assumes -seq 5 -prove-skip 1 -prove mem_ready 0 -falsify -show mem_ready
YOSYS
printf '%s\n' "PASS: native 32-bit bus control checks and transfer cover"
