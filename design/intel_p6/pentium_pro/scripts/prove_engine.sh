#!/usr/bin/env bash
# Keep the actual interconnect and all three allocation lanes. Bound the
# buffer sizes to fit a two-cycle proof of all three units in memory.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
log=work/formal/engine.log
"${YOSYS:-yosys}" -Q -p "
    read_slang --no-implicit-memories --threads 1 --top p6_ooo -GROB_N=6 -GRS_N=3 -D FORMAL_ENGINE -I formal src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv
    hierarchy -top p6_ooo
    proc
    flatten
    delete -output */o:*
    chformal -lower
    opt -fast
    simplemap t:\$dff t:\$mux t:\$and t:\$or t:\$not
    opt_clean -purge
    opt -fast
    sat -seq 2 -prove-skip 1 -verify -prove-asserts
" >"$log" 2>&1 || { tail -25 "$log"; exit 1; }
grep -q 'Import proof for assert' "$log"
grep -q SUCCESS "$log"
echo 'PASS: coupled RAT, ROB and RS transitions (6 ROB, 3 RS)'
