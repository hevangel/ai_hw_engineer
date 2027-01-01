#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
log=work/formal/l2-admit.log
"${YOSYS:-yosys}" -Q -p "
    read_slang --threads 1 --no-implicit-memories --top p6_l2 -GSETS=4 -D FORMAL_L2_ADMIT -I formal src/p6_l2.sv
    hierarchy -top p6_l2
    proc
    flatten
    chformal -lower
    opt -fast
    sat -seq 2 -prove-skip 1 -verify -prove-asserts
" >"$log" 2>&1 || { tail -25 "$log"; exit 1; }
grep -q 'Import proof for assert' "$log"
grep -q SUCCESS "$log"
echo "PASS: L2 fetch admission and miss selection"
