#!/bin/sh
# Am29000 Yosys synthesis script.
# Explicit SV compile order (package -> submodules -> top) for Yosys 0.71 native SV frontend.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/synth"
TOP_MODULE="amd_am29000"
TARGET=${1:-generic}

mkdir -p "$WORK_DIR"
echo "=== Running synthesis: $TOP_MODULE (target: $TARGET) ==="

SYNTH_SCRIPT="$WORK_DIR/synth_${TARGET}.ys"
cat > "$SYNTH_SCRIPT" << EOF
read_verilog -sv $DESIGN_DIR/src/amd_am29000_pkg.sv
read_verilog -sv $DESIGN_DIR/src/amd_am29000_alu.sv
read_verilog -sv $DESIGN_DIR/src/amd_am29000_mmu.sv
read_verilog -sv $DESIGN_DIR/src/amd_am29000_btc.sv
read_verilog -sv $DESIGN_DIR/src/amd_am29000.sv
hierarchy -check -top $TOP_MODULE
EOF

case "$TARGET" in
  generic)
    cat >> "$SYNTH_SCRIPT" << EOF
synth -top $TOP_MODULE -noabc
check -assert
stat
write_verilog -noattr $WORK_DIR/${TOP_MODULE}_synth.v
EOF
    ;;
  ice40)
    echo "synth_ice40 -top $TOP_MODULE -json $WORK_DIR/${TOP_MODULE}_ice40.json" >> "$SYNTH_SCRIPT"
    echo "check -assert" >> "$SYNTH_SCRIPT"
    echo "stat" >> "$SYNTH_SCRIPT"
    ;;
  ecp5)
    echo "synth_ecp5 -top $TOP_MODULE -json $WORK_DIR/${TOP_MODULE}_ecp5.json" >> "$SYNTH_SCRIPT"
    echo "check -assert" >> "$SYNTH_SCRIPT"
    echo "stat" >> "$SYNTH_SCRIPT"
    ;;
  *)
    echo "ERROR: Unknown target '$TARGET'" >&2
    exit 1
    ;;
esac

yosys -s "$SYNTH_SCRIPT" -l "$WORK_DIR/synth_${TARGET}.log"
grep -q "Printing statistics" "$WORK_DIR/synth_${TARGET}.log"
tail -35 "$WORK_DIR/synth_${TARGET}.log"
