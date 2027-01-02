#!/usr/bin/env bash
set -euo pipefail

DESIGN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${DESIGN_DIR}/work/obj"
mkdir -p "${WORK_DIR}"

echo "=== Verilator lint (motorola_68060) ==="
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME \
  "${DESIGN_DIR}/src/motorola_68060.sv"
echo "=== LINT OK ==="

echo "=== Verilator build & run (tb_m68060) ==="
verilator -cc --exe --build -j 0 \
  --top-module motorola_68060 \
  --Mdir "${WORK_DIR}" \
  --public-flat-rw \
  -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME \
  "${DESIGN_DIR}/src/motorola_68060.sv" \
  "${DESIGN_DIR}/tb/tb_m68060.cpp"

"${WORK_DIR}/Vmotorola_68060"

echo "=== Yosys hierarchy & check (motorola_68060) ==="
yosys -Q -q -p "read_verilog -sv ${DESIGN_DIR}/src/motorola_68060.sv; hierarchy -check -top motorola_68060; check"
echo "=== YOSYS HIERARCHY+CHECK OK ==="
