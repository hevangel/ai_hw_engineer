#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
WORK_DIR="$DESIGN_DIR/work/uvm"
UVM_DIR=${UVM_DIR:-/opt/uvm/1800.2-2017/src}
mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

xezim --simulate --sv2017 --error-exit -s tb_top \
    -I "$UVM_DIR" -D UVM_NO_DPI -D UVM_REPORT_DISABLE_FILE_LINE \
    "$UVM_DIR/uvm_pkg.sv" \
    "$SRC/intel_80186_pkg.sv" \
    "$SRC/intel_80186_alu.sv" \
    "$SRC/intel_80186_shift.sv" \
    "$SRC/intel_80186_muldiv.sv" \
    "$SRC/intel_80186_eu.sv" \
    "$SRC/intel_80186_clkgen.sv" \
    "$SRC/intel_80186_cs.sv" \
    "$SRC/intel_80186_timers.sv" \
    "$SRC/intel_80186_dma.sv" \
    "$SRC/intel_80186_pic.sv" \
    "$SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80186_biu.sv" \
    "$SRC/intel_80186_chip.sv" \
    "$DESIGN_DIR/tb/intel_80186_if.sv" \
    "$DESIGN_DIR/tb/intel_80186_uvm_pkg.sv" \
    "$DESIGN_DIR/tb/tb_top.sv" \
    --max-time 500000ns -l "$WORK_DIR/uvm.log" > "$WORK_DIR/console.log" 2>&1

cat "$WORK_DIR/uvm.log"
grep -q 'TEST PASSED: 8 UVM 80186 control/boundary scenarios; 0 failures' "$WORK_DIR/uvm.log"
grep -Eq 'UVM_ERROR[[:space:]]*:[[:space:]]*0' "$WORK_DIR/uvm.log"
grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0' "$WORK_DIR/uvm.log"
