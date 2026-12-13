#!/bin/sh
# Yosys synthesis check for the PDP-11/20 (KA11) Am29xx machine.
# The core array is replaced by synth/pdp11_memory_stub.sv (see the report).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"
cd "$ROOT"
yosys -p "
  read_verilog -sv -I system/pdp11_am29xx/src -I system/pdp11_am29xx/src/microcode \
    system/pdp11_am29xx/src/microcode/pdp11_uc.sv \
    system/pdp11_am29xx/synth/pdp11_memory_stub.sv \
    system/pdp11_am29xx/src/pdp11_io.sv \
    system/pdp11_am29xx/src/pdp11_ke11.sv \
    system/pdp11_am29xx/src/pdp11_dc11.sv \
    system/pdp11_am29xx/src/pdp11_tc11.sv \
    system/pdp11_am29xx/src/pdp11_kt11.sv \
    system/pdp11_am29xx/src/pdp11_disk.sv \
    system/pdp11_am29xx/src/pdp11_datapath.sv \
    system/pdp11_am29xx/src/pdp11_microseq.sv \
    system/pdp11_am29xx/src/pdp11_am29xx.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv \
    design/amd_am29xx/amd_am2910/src/amd_am2910.sv
  hierarchy -top pdp11_am29xx
  proc; opt; memory_collect; opt
  synth -top pdp11_am29xx
  check
  stat
" > "$SYSTEM/work/synth.log" 2>&1 || { grep -i error "$SYSTEM/work/synth.log" | head -3; echo "synthesis FAIL"; exit 1; }
echo "synthesis complete"
