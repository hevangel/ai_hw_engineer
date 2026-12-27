#!/usr/bin/env bash
# Bounded proofs from reset and reachability of a cover for each unit.
# Needs a Yosys with read_slang (see scripts/common.sh).
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work/formal
prove() {   # name, source, slang options, proof depth, cover depth, flip-flop conversion
    local top=k5_$2_props log=work/formal/$1.log
    if timeout "${LIMIT:-1200}" "$YOSYS" -Q -p "read_slang --threads 1 $3 --top $top src/k5_pkg.sv src/k5_$2.sv formal/$top.sv; prep -flatten -top $top; $6;
            chformal -lower; memory_map; opt -full; opt_clean;
            sat -set-assumes -seq $4 -verify -prove-asserts $top; sat -set-assumes -seq $5 -prove cov 0 -falsify $top" > "$log" 2>&1 &&
       grep -q "no model found: SUCCESS" "$log" && grep -q "model found: FAIL" "$log"; then
        echo "PASS: $1, $4 clocks, cover reached"
    else
        tail -n 25 "$log"
        echo "FAIL: $1"
        return 1
    fi
}
export -f prove
export YOSYS
printf '%s\n' \
    "rs4 rs '-G N=4 -G NP=2' 6 6 async2sync" \
    "rs2 rs '-G N=2 -G NP=1' 6 6 async2sync" \
    "alu0 alu '-G SH=0' 2 1 async2sync" \
    "alu1 alu '-G SH=1' 2 1 async2sync" \
    "biu biu '' 18 14 async2sync" \
    "biu-codepair biu '-G COV=1' 6 12 async2sync" \
    "tap tap '' 16 20 clk2fflogic" | xargs -P "$JOBS" -d '\n' -I{} bash -c 'prove {}'
