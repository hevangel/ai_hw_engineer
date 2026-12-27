#!/bin/sh
# Yosys synthesis of the board with the memories blackboxed (they map to
# external SRAM or block RAM on a target).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
. "$SYSTEM/scripts/sources.sh"
mkdir -p "$SYSTEM/work"
STUB="$SYSTEM/work/sg_memory_stub.v"
sed -n '/^module sg_memory/,/^);/p' "$SYSTEM/src/sg_memory.sv" |
    sed 's/logic/wire/; s/^module/(* blackbox *) module/' > "$STUB"
echo endmodule >> "$STUB"
RTL=$(printf '%s\n' $RTL | grep -v '/sg_memory.sv$' | tr '\n' ' ')
${YOSYS:-yosys} -q -l "$SYSTEM/work/synth.log" -p "read_verilog -sv $INC $STUB $RTL; hierarchy -check -top sega_sg_1000; synth -top sega_sg_1000; check -assert; select -assert-none t:\$_DLATCH*; stat"
grep -E 'Number of cells' "$SYSTEM/work/synth.log" | tail -1
echo "Synthesis check passed"
