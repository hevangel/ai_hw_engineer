#!/bin/sh
# Am29027 formal gate: SymbiYosys bmc (protocol/register invariants)
# and cover (non-vacuity). The ALU arithmetic is verified in the
# lockstep simulation against the exact-rational oracle (documented
# scope, testplan.md).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
SV2V="$DESIGN_DIR/work/tools/sv2v"
chmod +x "$SV2V" 2>/dev/null || true
mkdir -p "$WORK_DIR/sv"
# the RTL is SystemVerilog (packed structs/enums/ANSI functions); yosys
# needs plain Verilog, so convert through sv2v first
"$SV2V" --incdir "$DESIGN_DIR/formal" --incdir "$DESIGN_DIR/src"   "$DESIGN_DIR/src/amd_am29027_pkg.sv" "$DESIGN_DIR/src/amd_am29027_alu.sv"   "$DESIGN_DIR/src/amd_am29027.sv" "$DESIGN_DIR/formal/amd_am29027_props.sv"   > "$WORK_DIR/sv/formal.v"
cd "$DESIGN_DIR/formal"
sby -d "$WORK_DIR/amd_am29027_bmc" -f amd_am29027.sby bmc > "$WORK_DIR/bmc.log" 2>&1
sby -d "$WORK_DIR/amd_am29027_cover" -f amd_am29027.sby cover > "$WORK_DIR/cover.log" 2>&1
grep -q "DONE.*PASS" "$WORK_DIR/bmc.log"
grep -q "DONE.*PASS" "$WORK_DIR/cover.log"
