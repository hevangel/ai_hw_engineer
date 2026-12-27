#!/bin/sh
# Yosys synthesis check for the PDP-7 Am29xx machine.
# The core array is replaced by synth/pdp7_memory_stub.sv (see the report).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"
cd "$ROOT"
yosys -p "
  read_verilog -sv -I system/pdp7_am29xx/src \
    system/pdp7_am29xx/src/microcode/pdp7_uc.sv \
    system/pdp7_am29xx/synth/pdp7_memory_stub.sv \
    system/pdp7_am29xx/src/pdp7_io.sv \
    system/pdp7_am29xx/src/pdp7_drm.sv system/pdp7_am29xx/src/pdp7_lpt.sv system/pdp7_am29xx/src/pdp7_dt.sv system/pdp7_am29xx/src/pdp7_dpy.sv \
    system/pdp7_am29xx/src/pdp7_datapath.sv \
    system/pdp7_am29xx/src/pdp7_microseq.sv \
    system/pdp7_am29xx/src/pdp7_am29xx.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901.sv \
    design/amd_am29xx/amd_am2901/src/amd_am2901_alu.sv \
    design/amd_am29xx/amd_am2910/src/amd_am2910.sv
  hierarchy -top pdp7_am29xx
  proc; opt; memory_collect; opt
  synth -top pdp7_am29xx
  check
  stat
" > "$SYSTEM/work/synth.log" 2>&1 || { grep -i error "$SYSTEM/work/synth.log" | head -3; echo "synthesis FAIL"; exit 1; }
echo "synthesis complete"
