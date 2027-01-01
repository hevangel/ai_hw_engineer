#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
"${YOSYS:-yosys}" -Q -p 'read_slang --threads 1 --top p2_mmx_exec src/p2_mmx_alu.sv src/p2_mmx_exec.sv
proc; opt; check -assert
synth -noabc -top p2_mmx_exec
check -assert
stat' >work/synth.log
tail -24 work/synth.log
