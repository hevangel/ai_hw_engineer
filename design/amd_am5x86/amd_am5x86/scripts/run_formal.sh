#!/usr/bin/env bash
# Bounded checks from an arbitrary start (controller 8 core clocks, bus 14) and
# reachability covers. The bus check leaves bus_en free, so it holds for every
# clock ratio.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
logs=$(mktemp -d work/formal.XXXXXX)
# Newer Yosys releases keep assertions in $check cells until they are lowered.
lower=
if yosys -Q -p 'help chformal' | grep -q -- -lower; then lower='chformal -lower'; fi
trap 'rm -rf "$logs"' EXIT

controller() {
    cat > "$logs/controller.ys" <<YOSYS
    read_verilog -sv src/amd_am5x86_pkg.sv src/amd_am5x86_cache.sv
    read_verilog -formal -D FORMAL_CONTROLLER -sv src/amd_am5x86_cache_controller.sv
    prep -top amd_am5x86_cache_controller
    cd amd_am5x86_cache_controller
    # The array look-up is abstracted: any hit, state and data each clock.
    delete t:amd_am5x86_cache
    setundef -undriven -anyseq
    $lower
    memory_map
    opt
    sat -set-assumes -seq 8 -timeout 300 -verify -prove-asserts
    sat -set-assumes -seq 8 -prove array_flush 0 -falsify
    sat -set-assumes -seq 3 -prove-skip 1 -prove hitm 0 -falsify
    sat -set-assumes -seq 3 -prove-skip 1 -prove copy_valid 0 -falsify
YOSYS
    yosys -Q -s "$logs/controller.ys"
}

bus() {
    cat > "$logs/bus.ys" <<YOSYS
    read_verilog -sv src/amd_am5x86_pkg.sv
    read_verilog -formal -D FORMAL_BUS -sv src/amd_am5x86_bus.sv
    prep -top amd_am5x86_bus
    cd amd_am5x86_bus
    $lower
    opt
    sat -set-assumes -seq 14 -timeout 300 -verify -prove-asserts
    sat -set-assumes -seq 8 -prove-skip 1 -prove mem_ready 0 -falsify
    sat -set-assumes -seq 8 -prove-skip 1 -prove wb_ready 0 -falsify
    sat -set-assumes -seq 8 -prove-skip 1 -prove hlda 0 -falsify
    sat -set-assumes -seq 8 -prove-skip 1 -prove previous_burst 0 -falsify
YOSYS
    yosys -Q -s "$logs/bus.ys"
}

controller > "$logs/controller" 2>&1 &
first=$!
bus > "$logs/bus" 2>&1 &
second=$!
status=0
wait "$first" || { tail -n 80 "$logs/controller"; status=1; }
wait "$second" || { tail -n 80 "$logs/bus"; status=1; }
[ "$status" -eq 0 ] || exit 1
[ "$(cat "$logs/controller" "$logs/bus" | grep -c "no model found: SUCCESS")" -eq 2 ]
[ "$(cat "$logs/controller" "$logs/bus" | grep -c "model found: FAIL")" -eq 7 ]
printf '%s\n' "PASS: controller and bus bounded checks, 7 covers reached"
