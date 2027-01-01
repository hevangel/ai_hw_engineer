#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
{
    echo 'read_slang --threads 1 --top mmx_bytes src/p2_mmx_alu.sv formal/mmx_bytes.sv'
    echo 'proc; flatten; opt; check -assert'
    for op in 60 68 fc f8 dc d8 ec e8; do
        echo "sat -set opcode 8'h$op -prove ok 1 -verify"
    done
} >work/bytes.ys
"${YOSYS:-yosys}" -Q -s work/bytes.ys >work/formal.log
test "$(grep -c SUCCESS work/formal.log)" -eq 8
echo 'PASS 8 byte operation proofs'
"${YOSYS:-yosys}" -Q -p 'read_slang --threads 1 --top mmx_retire src/p2_mmx_alu.sv src/p2_mmx_exec.sv formal/mmx_retire.sv
proc; flatten; opt; check -assert
sat -prove ok 1 -verify' >work/retire.log
grep -q SUCCESS work/retire.log
echo 'PASS MMX retirement safety'
