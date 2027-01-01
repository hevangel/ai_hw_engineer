#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../pentium_pro"
mkdir -p work/formal
cp ../pentium_ii/src/p2_mmx_{alu,exec}.sv ../pentium_ii/formal/mmx_rename.sv work/formal/
for width in 1 4; do
    log="work/formal/mmx-rename-$width.log"
    "${YOSYS:-yosys}" -Q -p "
        read_slang --threads 1 -DPENTIUM_II --top mmx_rename -GN=$width src/p6_pkg.sv src/p6_ucode_pkg.sv src/p6_xlat.sv src/p6_fill.sv src/p6_urom.sv src/p6_decode.sv work/formal/p2_mmx_alu.sv work/formal/p2_mmx_exec.sv work/formal/mmx_rename.sv
        proc; flatten; opt; check -assert
        sat -prove ok 1 -verify -show opcode,rg,rm,imm
    " >"$log" 2>&1 || { tail -25 "$log"; exit 1; }
    grep -q SUCCESS "$log"
    echo "PASS MMX rename and tag state, decoder width $width"
done
