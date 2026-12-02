#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
M000_DIR="$(dirname "$DESIGN_DIR")/am29000"
M030_DIR="$(dirname "$DESIGN_DIR")/am29030"
M040_DIR="$(dirname "$DESIGN_DIR")/am29040"
M200_DIR="$(dirname "$DESIGN_DIR")/am29200"
M240_DIR="$(dirname "$DESIGN_DIR")/am29240"
REPO_ROOT=$(CDPATH= cd -- "$DESIGN_DIR/../../../.." && pwd)
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

python3 "$M000_DIR/scripts/generate_oracle.py" --check-table
for seed in 29000 29001 29002; do
  python3 "$M000_DIR/scripts/generate_oracle.py" --vectors --seed "0x$seed" --out "$WORK_DIR/vectors_${seed}.txt"
done
python3 "$M000_DIR/scripts/generate_oracle.py" --sw-vectors --out "$WORK_DIR/sw_vectors.txt"

G11_IMG="${NANOCHESS_DISK_IMG:-$REPO_ROOT/work/am29xxx_refs/nanochess_am29000/disk.img}"
G11_ARG=""
if [ -f "$G11_IMG" ]; then
  python3 "$M000_DIR/scripts/generate_oracle.py" --g11-vectors --g11-img "$G11_IMG" --out "$WORK_DIR/g11_vectors.txt"
  G11_ARG="$WORK_DIR/g11_vectors.txt"
fi

verilator --cc --exe --build -Wall --Wno-DECLFILENAME --top-module tb_top \
  --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2 -DIS_29245' \
  "$M000_DIR/src/amd_am29000_pkg.sv" \
  "$M000_DIR/src/amd_am29000_alu.sv" \
  "$M000_DIR/src/amd_am29000_mmu.sv" \
  "$M000_DIR/src/amd_am29000_btc.sv" \
  "$M000_DIR/src/amd_am29000.sv" \
  "$M030_DIR/src/amd_am29030_icache.sv" \
  "$M030_DIR/src/amd_am29030_jtag.sv" \
  "$M040_DIR/src/amd_am29040_dcache.sv" \
  "$M200_DIR/src/amd_am29200_periph.sv" \
  "$M240_DIR/src/amd_am29240.sv" \
  "$DESIGN_DIR/src/amd_am29245.sv" \
  "$DESIGN_DIR/tb/tb_top.sv" \
  "$M240_DIR/tb/tb_am29240_driver.cpp" > "$WORK_DIR/build.log" 2>&1

"$WORK_DIR/obj/Vtb_top" "$WORK_DIR" "$G11_ARG" | tee "$WORK_DIR/run.log"
grep -q "TEST PASSED" "$WORK_DIR/run.log"
