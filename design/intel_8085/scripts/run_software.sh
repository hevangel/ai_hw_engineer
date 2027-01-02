#!/bin/sh
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/native"
SW="$DESIGN_DIR/work/software"
mkdir -p "$OUT" "$SW"

for program in TST8080 8080PRE CPUTEST; do
    if [ ! -f "$SW/$program.COM" ]; then
        curl --fail --location "https://altairclone.com/downloads/cpu_tests/$program.COM" -o "$SW/$program.COM"
    fi
done
printf '%s\n' \
    "9561c6fb6c99efe3de00eb77e4044fd102151058b39ac2d7bce10483838a08e7  $SW/TST8080.COM" \
    "18eb3c79cba42c0718f160be6a1853cb64cdce7aa47d65780189a57bdd98c4e0  $SW/8080PRE.COM" \
    "e61a9a75348c774486c2207080ea4effbf6c2367fdace31b0731081a4144030b  $SW/CPUTEST.COM" | sha256sum -c -

echo "== building native 8085 runner =="
verilator --cc --exe --build -O2 -Wno-fatal -j 4 --top-module intel_8085_chip \
    -Mdir "$OUT" -o runner \
    "$SRC/intel_8085_alu.sv" "$SRC/intel_8085.sv" "$SRC/intel_8085_chip.sv" \
    "$DESIGN_DIR/tb/tb_8085_native.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }

"$OUT/runner" --features
"$OUT/runner" --cpm "$SW/TST8080.COM" "CPU IS OPERATIONAL"
"$OUT/runner" --cpm "$SW/8080PRE.COM" "8080 Preliminary tests complete"
"$OUT/runner" --cpm "$SW/CPUTEST.COM" "CPU TESTS OK"
echo "=== Intel 8085 native features & historical software PASSED ==="
