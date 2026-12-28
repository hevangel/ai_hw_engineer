#!/usr/bin/env bash
# Builds and runs the tests of predecode, scan, alignment and early decode.
# SEED and COUNT (random programs) may be set. PART: only these parts.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
mkdir -p work
build() {
    verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 \
        -y src --Mdir "work/$1" --top-module "tb_$1" src/k7_pkg.sv "tb/tb_$1.sv" "tb/$1.cpp" > "work/build_$1.log" 2>&1 ||
        { tail -n 30 "work/build_$1.log"; exit 1; }
}
build decode
export PYTHON
printf '%s\n' ${PART:-map stream rate integer x87 table rules} | xargs -P "$JOBS" -I{} \
    "$PYTHON" tb/test_decode.py work/decode/Vtb_decode "${SEED:-1}" "${COUNT:-2000}" {}
