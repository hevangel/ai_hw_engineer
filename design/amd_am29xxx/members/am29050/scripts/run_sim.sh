#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
M000_DIR="$(dirname "$DESIGN_DIR")/am29000"
REPO_ROOT=$(CDPATH= cd -- "$DESIGN_DIR/../../../.." && pwd)
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

# 1. Independent IEEE-754 FPU unit lockstep (957 SP/DP vectors)
python3 "$SCRIPT_DIR/generate_fpu_oracle.py" --check-table --out "$WORK_DIR/fpu_vecs.txt"
verilator --cc --exe --build -j 0 -Wall --Mdir "$WORK_DIR/obj_fpu"   --top-module amd_am29050_fpu   "$DESIGN_DIR/src/amd_am29050_fpu.sv"   "$DESIGN_DIR/tb/tb_fpu_unit.cpp"   -o "$WORK_DIR/sim_fpu" > "$WORK_DIR/build_fpu.log" 2>&1
"$WORK_DIR/sim_fpu" "$WORK_DIR/fpu_vecs.txt" | tee "$WORK_DIR/run_fpu.log"
grep -q "failures=0" "$WORK_DIR/run_fpu.log"

# 2. Full 4-stage Am29050 CPU simulation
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

verilator --cc --exe --build -Wall --Wno-DECLFILENAME --top-module tb_top   --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2'   "$M000_DIR/src/amd_am29000_pkg.sv"   "$M000_DIR/src/amd_am29000_alu.sv"   "$M000_DIR/src/amd_am29000_mmu.sv"   "$DESIGN_DIR/src/amd_am29050_btc.sv"   "$DESIGN_DIR/src/amd_am29050_fpu.sv"   "$DESIGN_DIR/src/amd_am29050.sv"   "$DESIGN_DIR/tb/tb_top.sv"   "$DESIGN_DIR/tb/tb_am29050_driver.cpp" > "$WORK_DIR/build.log" 2>&1

"$WORK_DIR/obj/Vtb_top" "$WORK_DIR" "$G11_ARG" | tee "$WORK_DIR/run.log"
grep -q "TEST PASSED" "$WORK_DIR/run.log"
