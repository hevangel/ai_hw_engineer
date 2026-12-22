#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SHARED_SRC="$DESIGN_DIR/../intel_80186/src"
SRC="$DESIGN_DIR/src"
WORK_DIR="$DESIGN_DIR/work/uvm"
UVM_DIR=${UVM_DIR:-/opt/uvm/1800.2-2017/src}
mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

xezim --simulate --sv2017 --error-exit -s tb_top \
    -I "$UVM_DIR" -D UVM_NO_DPI -D UVM_REPORT_DISABLE_FILE_LINE \
    "$UVM_DIR/uvm_pkg.sv" \
    "$SHARED_SRC/intel_80186_pkg.sv" \
    "$SHARED_SRC/intel_80186_alu.sv" \
    "$SHARED_SRC/intel_80186_shift.sv" \
    "$SHARED_SRC/intel_80186_muldiv.sv" \
    "$SHARED_SRC/intel_80186_eu.sv" \
    "$SHARED_SRC/intel_80186_clkgen.sv" \
    "$SHARED_SRC/intel_80186_cs.sv" \
    "$SHARED_SRC/intel_80186_timers.sv" \
    "$SHARED_SRC/intel_80186_dma.sv" \
    "$SHARED_SRC/intel_80186_pic.sv" \
    "$SHARED_SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80188_biu.sv" \
    "$SRC/intel_80188_chip.sv" \
    "$DESIGN_DIR/tb/intel_80188_if.sv" \
    "$DESIGN_DIR/tb/intel_80188_uvm_pkg.sv" \
    "$DESIGN_DIR/tb/tb_top.sv" \
    --max-time 600000ns -l "$WORK_DIR/uvm.log" > "$WORK_DIR/console.log" 2>&1

cat "$WORK_DIR/uvm.log"
grep -q 'TEST PASSED: 8 UVM 80188 control/boundary scenarios; 0 failures' "$WORK_DIR/uvm.log"
grep -Eq 'UVM_ERROR[[:space:]]*:[[:space:]]*0' "$WORK_DIR/uvm.log"
grep -Eq 'UVM_FATAL[[:space:]]*:[[:space:]]*0' "$WORK_DIR/uvm.log"
