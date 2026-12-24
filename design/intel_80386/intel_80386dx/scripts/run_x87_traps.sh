#!/bin/sh
# Stores blocked by unmasked x87 exceptions: tb/x87_traps.s on the core with
# an 80387 and on the 386 SX pins with an 80387SX.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
D=$(dirname "$SCRIPT_DIR")
OUT=$D/work/x87_traps
mkdir -p "$OUT"
as --32 "$D/tb/x87_traps.s" -o "$OUT/program.o"
ld -m elf_i386 -Ttext=0x1000 -e start "$OUT/program.o" -o "$OUT/program.elf"
objcopy -O binary -j .text "$OUT/program.elf" "$OUT/program.bin"
symbol() { nm "$OUT/program.elf" | awk -v name="$1" '$3 == name { print $1 }'; }

X87=$D/../../intel_8087/src
C387=$D/../../intel_80387
CORE="$D/src/intel_80386_pkg.sv $D/src/intel_80386_decode.sv $D/src/intel_80386_divider.sv $D/src/intel_80386_core.sv"
CORE="$CORE $X87/intel_8087_alu.sv $X87/intel_8087_trans.sv $X87/intel_8087.sv $C387/intel_80387dx/src/intel_80387_cpi.sv"
SX="$D/src/intel_80386_pfq.sv $D/src/intel_80386sx_bus.sv $D/../intel_80386sx/src/intel_80386sx.sv $C387/intel_80387sx/src/intel_80387sx.sv"

run() {     # name, extra Verilator options and sources
  name=$1; shift
  verilator --cc --exe --build -O2 -j 2 -Wno-fatal -Wno-lint --top-module i386_sys -I"$D/src" -I"$X87" \
    -Mdir "$OUT/$name" -o tb_x87_traps $CORE "$@" "$D/tb/i386_sys.sv" "$D/tb/tb_x87_traps.cpp" \
    > "$OUT/$name.log" 2>&1 || { tail -30 "$OUT/$name.log"; return 1; }
  printf '%s ' "$name"
  "$OUT/$name/tb_x87_traps" "$OUT/program.bin" "$(symbol start)" "$(symbol pass)"
}
run core & core=$!
run sx +define+BUS_SX -CFLAGS -DBUS_SX $SX & sx=$!
status=0
wait $core || status=1
wait $sx || status=1
exit $status
