#!/usr/bin/env bash
# Builds and runs the tests of the decoder, the integer core, and the core with caches.
# SEED and COUNT (random programs) may be set. The core with caches gets a third of COUNT.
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
build core
export PYTHON
for part in "decode table" "decode length" "decode stream" "decode rules" "decode vector" \
        "exec timing" "exec stream" "exec units" "exec ops" \
        "core stream" "core smc" "core cache" "core rules"; do
    echo "$part"
done | xargs -P "$JOBS" -L 1 bash -c \
    '"$PYTHON" "tb/test_$2.py" "work/$2/Vtb_$2" "$0" "$([ "$2" = core ] && echo $(($1 / 3)) || echo "$1")" "$3"' "${SEED:-1}" "${COUNT:-3000}"
echo "PASS: simulation"
