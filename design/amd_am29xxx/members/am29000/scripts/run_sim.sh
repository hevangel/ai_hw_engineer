#!/bin/sh
# Am29000 simulation gate:
# 1. Multi-seed & multi-timing-profile Oracle lockstep replay
# 2. Hardware bus channel, arbitration, LOCK, test/MSERR & BTC tests
# 3. MMU/TLB, protection, alignment, timer, WAIT, INTR & WARN tests
# 4. Real-software subroutine/trap-emulation benchmark + 1997 G11 boot ROM
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
REPO_ROOT=$(CDPATH= cd -- "$DESIGN_DIR/../../../.." && pwd)
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
for seed in 29000 29001 29002; do
  python3 "$SCRIPT_DIR/generate_oracle.py" --vectors --seed "0x$seed" --out "$WORK_DIR/vectors_${seed}.txt"
done
python3 "$SCRIPT_DIR/generate_oracle.py" --sw-vectors --out "$WORK_DIR/sw_vectors.txt"

G11_IMG="${NANOCHESS_DISK_IMG:-$REPO_ROOT/work/am29xxx_refs/nanochess_am29000/disk.img}"
G11_ARG=""
if [ -f "$G11_IMG" ]; then
  python3 "$SCRIPT_DIR/generate_oracle.py" --g11-vectors --g11-img "$G11_IMG" --out "$WORK_DIR/g11_vectors.txt"
  G11_ARG="$WORK_DIR/g11_vectors.txt"
else
  echo "INFO: $G11_IMG not present; running self-contained SW benchmark and Stage 1-3 suites."
fi

verilator --cc --exe --build -Wall --top-module tb_top \
  --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2' \
  "$DESIGN_DIR/src/amd_am29000_pkg.sv" \
  "$DESIGN_DIR/src/amd_am29000_alu.sv" \
  "$DESIGN_DIR/src/amd_am29000_mmu.sv" \
  "$DESIGN_DIR/src/amd_am29000_btc.sv" \
  "$DESIGN_DIR/src/amd_am29000.sv" \
  "$DESIGN_DIR/tb/tb_top.sv" \
  "$DESIGN_DIR/tb/tb_am29000_driver.cpp" > "$WORK_DIR/build.log" 2>&1

"$WORK_DIR/obj/Vtb_top" "$WORK_DIR" "$G11_ARG" | tee "$WORK_DIR/run.log"
grep -q "TEST PASSED" "$WORK_DIR/run.log"
