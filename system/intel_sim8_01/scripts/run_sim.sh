#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
cd "$SYSTEM"
sh scripts/run_lint.sh
# Assemble firmware images.
python3 scripts/asm8008.py firmware/a0800_tty.asm build/a0800_tty.hex --lst build/a0800_tty.lst
python3 scripts/asm8008.py firmware/a0801_cstest.asm build/a0801_cstest.hex --lst build/a0801_cstest.lst
python3 scripts/asm8008.py firmware/a0802_ramtest.asm build/a0802_ramtest.hex --lst build/a0802_ramtest.lst
# Example program paper-tape images (BNPF-ish octal, monitor format).
python3 scripts/make_tape.py build/a0802_ramtest.hex build/a0802_ramtest.tape
python3 scripts/make_tape.py build/a0801_cstest.hex build/a0801_cstest.tape
# Simulate.
verilator --cc --exe --build --timing --top-module tb_sim8_01 \
  -Mdir build/obj_tb \
  --CFLAGS "-std=c++17" \
  --binary tb/tb_sim8_01.sv \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
  src/tty_interface.sv src/sim8_01.sv
./build/obj_tb/Vtb_sim8_01 --rom build/monitor_a0862.hex
echo "sim8_01 simulation flow passed"
