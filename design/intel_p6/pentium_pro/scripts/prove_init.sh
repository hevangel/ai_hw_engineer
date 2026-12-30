#!/usr/bin/env bash
# Isolate the reset cone before SAT. Retain arbitrary previous register
# contents and both values of warm. General recovery runs in run_formal.sh.
# Use combinational simplification only. Folding constant D inputs into
# register outputs would erase the unconstrained pre-INIT values.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
log=work/formal/init.log
"${YOSYS:-yosys}" -Q -p "
    read_slang --no-implicit-memories --top p6_rob -GPOWER_ON=1 -D FORMAL_SEQ -D CHECK_INIT -I formal src/p6_pkg.sv src/p6_rob.sv
    hierarchy -top p6_rob
    proc
    flatten
    delete -output */o:*
    chformal -lower
    connect -set rst_n 1'b0
    opt_expr; opt_clean; opt_expr
    opt_clean -purge
    sat -seq 2 -prove-skip 1 -verify -prove-asserts
" >"$log" 2>&1 || { tail -20 "$log"; exit 1; }
grep -q 'Import proof for assert' "$log"
grep -q SUCCESS "$log"
echo 'PASS: reset and INIT register state'
