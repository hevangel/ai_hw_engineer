#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
for depth in 1 4; do
    log=work/formal/bus-$depth.log
    "${YOSYS:-yosys}" -Q -p "
        read_slang --threads 1 --no-implicit-memories --top p6_bus -GIOQ=$depth -D FORMAL_BUS -I formal src/p6_bus.sv
        hierarchy -top p6_bus
        proc
        flatten
        chformal -lower
        opt -fast
        sat -seq 2 -prove-skip 1 -verify -prove-asserts
    " >"$log" 2>&1 || { tail -25 "$log"; exit 1; }
    grep -q 'Import proof for assert' "$log"
    grep -q SUCCESS "$log"
    echo "PASS: bus credits, backpressure and hard responses at IOQ=$depth"
done
