#!/bin/sh
# Am29027 synthesis gate: yosys elaboration and check -assert.
# -noabc: the multiplier array does not converge under abc mapping in
# practical time (documented member limit), so this gate is elaboration
# + structural check only, like the other datapath members.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/synth"
SV2V="$DESIGN_DIR/work/tools/sv2v"
chmod +x "$SV2V" 2>/dev/null || true
mkdir -p "$WORK_DIR/sv"
# SystemVerilog -> plain Verilog for yosys (sv2v)
"$SV2V" --incdir "$DESIGN_DIR/src"   "$DESIGN_DIR/src/amd_am29027_pkg.sv" "$DESIGN_DIR/src/amd_am29027_alu.sv"   "$DESIGN_DIR/src/amd_am29027.sv" > "$WORK_DIR/sv/synth.v"
yosys -p "read_verilog $WORK_DIR/sv/synth.v; hierarchy -top amd_am29027; proc; opt; check -assert; stat" -l "$WORK_DIR/synth.log"
grep -q "Printing statistics" "$WORK_DIR/synth.log"
