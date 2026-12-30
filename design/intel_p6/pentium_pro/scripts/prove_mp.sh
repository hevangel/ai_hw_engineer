#!/usr/bin/env bash
# Bounded election proof starting with hardware reset.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
log=work/formal/mp.log
"${YOSYS:-yosys}" -Q -p '
    read_slang --top mp_formal src/p6_pkg.sv src/p6_mp.sv formal/mp.sv
    hierarchy -top mp_formal
    proc
    flatten
    chformal -lower
    opt -fast
    sat -seq 10 -set rst_n 1 -set-at 1 rst_n 0 -verify -prove-asserts
' >"$log" 2>&1 || { tail -25 "$log"; exit 1; }
grep -q 'Import proof for assert' "$log"
grep -q SUCCESS "$log"
echo 'PASS: three-agent bootstrap election through ten samples'
