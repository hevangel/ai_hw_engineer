#!/bin/sh
# Lint the three tops with every Verilator warning on.
#
# Unused encodings in the shared header, unused carry bits of split sums, and
# observation ports that the native top leaves open are expected.
set -eu

DESIGN_DIR=$(dirname "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)")
VERILATOR=${VERILATOR:-verilator}
for top in zilog_z80 zilog_z80_native zilog_z80_timed; do
    extra=
    [ "$top" = zilog_z80 ] || extra="$DESIGN_DIR/src/$top.sv"
    "$VERILATOR" --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY \
        -I"$DESIGN_DIR/src" --top-module "$top" \
        "$DESIGN_DIR/src/zilog_z80_alu.sv" "$DESIGN_DIR/src/zilog_z80.sv" $extra
done
echo "PASS: verilator -Wall lint (zilog_z80, zilog_z80_native, zilog_z80_timed)"
