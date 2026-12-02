#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29050"
M000="$ROOT/design/amd_am29xxx/members/am29000"
WORK="$DES/work/synth"
mkdir -p "$WORK"
SYNTH_SCRIPT="$WORK/synth.ys"
cat > "$SYNTH_SCRIPT" << YSEOF
read_verilog -sv $M000/src/amd_am29000_pkg.sv
read_verilog -sv $M000/src/amd_am29000_alu.sv
read_verilog -sv $M000/src/amd_am29000_mmu.sv
read_verilog -sv $DES/src/amd_am29050_btc.sv
read_verilog -sv $DES/src/amd_am29050_fpu.sv
read_verilog -sv $DES/src/amd_am29050.sv
synth -top amd_am29050 -noabc
check -assert
stat
write_verilog -noattr $WORK/amd_am29050_synth.v
YSEOF
yosys -s "$SYNTH_SCRIPT" -l "$WORK/synth_generic.log"
grep -q "Printing statistics" "$WORK/synth_generic.log"
tail -25 "$WORK/synth_generic.log"
