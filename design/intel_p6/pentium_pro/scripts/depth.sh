#!/usr/bin/env bash
# Size and longest path of one unit in two-input gates: depth.sh TOP [slang options, for example -GRS_N=8]
# ABC keeps the depth here; its usual area script builds long carry chains. p6_rs needs about five minutes.
set -euo pipefail
cd "$(dirname "$0")/.."
top=$1; shift; o=work/depth/$top; mkdir -p "$o"
printf 'strash\nifraig\ndch\nmap\n' > "$o/abc"
yosys -m slang -p "read_slang --top $top $* -y src src/p6_pkg.sv src/p6_ucode_pkg.sv src/$top.sv; synth -flatten -top $top -run begin:fine; memory -nomap; opt -full; memory_map; techmap; opt -fast; abc -g AND,OR,XOR,MUX,NAND,NOR -script $o/abc; opt_clean; tee -o $o/stat stat; tee -o $o/ltp ltp -noff" > "$o/log" 2>&1 || { tail -3 "$o/log"; exit 1; }
echo "$top $* $(grep -m1 ' cells$' "$o/stat") depth $(grep -o 'length=[0-9]*' "$o/ltp")"
