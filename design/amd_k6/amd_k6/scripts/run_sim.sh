#!/usr/bin/env bash
# Builds and runs the tests of the decoder, the integer core, the floating-point and multimedia units, the bus unit with the
# other pins, the core with caches and microcode on a board, and the top module with its pads.
# Needs qemu-system-i386 (Debian, Ubuntu: qemu-system-x86) and GNU as and ld, and has to run on
# an x86 processor that can run 32-bit programs: the x87 and MMX results are compared with it.
# SEED and COUNT (random programs) may be set. The core with caches and protected mode get a third of COUNT, real mode a sixth, x87, MMX and branch programs a tenth.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
mkdir -p work
build() {
    verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 \
        -y src --Mdir "work/$1" --top-module "tb_$1" src/k6_pkg.sv "tb/tb_$1.sv" "tb/$1.cpp" \
        > "work/build_$1.log" 2>&1 || {
        tail -n 30 "work/build_$1.log"
        exit 1
    }
}
build decode
build exec
build fpu
build mmx
build biu
build core
build k6
./work/k6/Vtb_k6
export PYTHON
./work/mmx/Vtb_mmx "${SEED:-1}" "$((${COUNT:-3000} * 1000))"
# Four seeds of the bus unit, 200 bus clocks for each random program
for i in 0 1 2 3; do echo "$((${SEED:-1} * 4 + i)) $((${COUNT:-3000} * 200))"; done |
    xargs -P "$JOBS" -L 1 bash -c './work/biu/Vtb_biu "$0" "$1" > "work/biu_$0.log" || { cat "work/biu_$0.log"; exit 1; }; tail -n 3 "work/biu_$0.log"'
for i in 0 1 2 3; do echo "$((${SEED:-1} * 4 + i)) $((${COUNT:-3000} * 200))"; done |
    xargs -P "$JOBS" -L 1 bash -c './work/fpu/Vtb_fpu "$0" "$1" > "work/fpu_$0.log" || { cat "work/fpu_$0.log"; exit 1; }; tail -n 1 "work/fpu_$0.log"'
for part in "decode table" "decode length" "decode stream" "decode rules" "decode vector" \
        "exec timing" "exec stream" "exec units" "exec ops" \
        "core stream" "core smc" "core cache" "core vector" "core rules" "real" "sys" "segments" "protect" "levels" "switch" "tasks" "pins" "x87" "mmx" "branch"; do
    echo "$part"
done | xargs -P "$JOBS" -L 1 bash -c \
    'case $2 in
        real) exec "$PYTHON" tb/test_real.py work/core/Vtb_core "$0" "$(($1 / 6))" ;;
        x87) exec "$PYTHON" tb/test_x87.py work/core/Vtb_core "$0" "$(($1 / 10))" ;;
        branch) exec "$PYTHON" tb/test_branch.py work/core/Vtb_core "$0" "$(($1 / 10))" ;;
        mmx) exec "$PYTHON" tb/test_x87.py work/core/Vtb_core "$0" "$(($1 / 10))" --mmx ;;
        levels | tasks) exec "$PYTHON" "tb/test_$2.py" work/core/Vtb_core "$0" "$(($1 / 3))" ;;
        sys | segments | protect | switch | pins) exec "$PYTHON" "tb/test_$2.py" work/core/Vtb_core ;;
    esac
    "$PYTHON" "tb/test_$2.py" "work/$2/Vtb_$2" "$0" "$([ "$2" = core ] && echo $(($1 / 3)) || echo "$1")" "$3"' "${SEED:-1}" "${COUNT:-3000}"
echo "PASS: simulation"
