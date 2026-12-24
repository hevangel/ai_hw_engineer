#!/bin/sh
# Yosys synthesis check for the PDP-10 (KA10) Am29xx machine.
# The core array is replaced by synth/pdp10_memory_stub.sv (see the report).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"
cd "$ROOT"
yosys -p "
  read_verilog -sv -I system/pdp10_am29xx/src -I system/pdp10_am29xx/src/microcode \
    system/pdp10_am29xx/src/microcode/pdp10_uc.sv \
    system/pdp10_am29xx/synth/pdp10_memory_stub.sv \
    system/pdp10_am29xx/src/pdp10_rp10.sv \
    system/pdp10_am29xx/src/pdp10_td10.sv \
    system/pdp10_am29xx/src/pdp10_io.sv \
    system/pdp10_am29xx/src/pdp10_datapath.sv \
    system/pdp10_am29xx/src/pdp10_microseq.sv \
    system/pdp10_am29xx/src/pdp10_am29xx.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv \
    design/amd_am29xx/amd_am2910/src/amd_am2910.sv
  hierarchy -top pdp10_am29xx
  proc; opt; memory_collect; opt
  synth -top pdp10_am29xx
  check
  stat
" > "$SYSTEM/work/synth.log" 2>&1 || { grep -i error "$SYSTEM/work/synth.log" | head -3; echo "synthesis FAIL"; exit 1; }
echo "synthesis complete"
