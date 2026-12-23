#!/usr/bin/env bash
# Generic synthesis of the complete chip to coarse cells and memories.
# Fails on inferred latches, undriven or multiply driven nets and loops.
# Needs a Yosys with read_slang (see scripts/common.sh).
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
"$YOSYS" -Q -p "read_slang --threads 1 -G MODEL=${MODEL:-1} --top amd_k5 -y src $packages src/amd_k5.sv;
    hierarchy -check -top amd_k5; proc; opt_expr; opt_clean; check -assert; select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr;
    memory_collect; opt_clean; stat" > work/synth.log 2>&1 || { tail -n 30 work/synth.log; exit 1; }
sed -n '/=== amd_k5 ===/,$p' work/synth.log
echo "PASS: synthesis of Model ${MODEL:-1}"
