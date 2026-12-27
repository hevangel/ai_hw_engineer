#!/bin/sh
# Randomized protected-mode ModR/M forms against Unicorn. Usage: [count]
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_modrm.py "${1:-300}"
verilator --binary --timing -Wall --top-module tb_protected_modrm --Mdir work/protected_modrm_bench \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_modrm.sv
pass=0 stop=0 expected=0
while read -r name bytes must; do
    out=$(work/protected_modrm_bench/Vtb_protected_modrm "+fixture=$name" 2>&1) || {
        echo "FAIL $name $bytes"; echo "$out" | grep -m2 -E "Fatal|Error"; exit 1; }
    line=$(printf '%s\n' "$out" | grep -E '^(PASS|STOP) ' || true)
    case "$line" in
        PASS*) pass=$((pass + 1)) ;;
        "STOP "*" 1") expected=$((expected + 1)) ;;
        STOP*) stop=$((stop + 1)); echo "unsupported $bytes" ;;
        *) echo "FAIL $name: no result"; exit 1 ;;
    esac
done < work/protected_modrm/manifest.txt
echo "PASS protected ModR/M: $pass retired, $expected limit stops, $stop unsupported forms"
