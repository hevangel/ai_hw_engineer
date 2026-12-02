#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29245"
M000="$ROOT/design/amd_am29xxx/members/am29000"
M030="$ROOT/design/amd_am29xxx/members/am29030"
M040="$ROOT/design/amd_am29xxx/members/am29040"
M200="$ROOT/design/amd_am29xxx/members/am29200"
M240="$ROOT/design/amd_am29xxx/members/am29240"
WORK="$DES/work/synth"
mkdir -p "$WORK"
SYNTH_SCRIPT="$WORK/synth.ys"
cat > "$SYNTH_SCRIPT" << YSEOF
read_verilog -sv $M000/src/amd_am29000_pkg.sv
read_verilog -sv $M000/src/amd_am29000_alu.sv
read_verilog -sv $M000/src/amd_am29000_mmu.sv
read_verilog -sv $M000/src/amd_am29000_btc.sv
read_verilog -sv $M000/src/amd_am29000.sv
read_verilog -sv $M030/src/amd_am29030_icache.sv
read_verilog -sv $M030/src/amd_am29030_jtag.sv
read_verilog -sv $M040/src/amd_am29040_dcache.sv
read_verilog -sv $M200/src/amd_am29200_periph.sv
read_verilog -sv $M240/src/amd_am29240.sv
read_verilog -sv $DES/src/amd_am29245.sv
synth -top amd_am29245 -noabc
check -assert
stat
write_verilog -noattr $WORK/amd_am29245_synth.v
YSEOF
yosys -s "$SYNTH_SCRIPT" -l "$WORK/synth_generic.log"
grep -q "Printing statistics" "$WORK/synth_generic.log"
tail -25 "$WORK/synth_generic.log"
