#!/usr/bin/env bash
# Builds and runs the decoder tests. SEED and COUNT (random programs) may be set.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
mkdir -p work
verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -y src --Mdir work/decode \
    --top-module tb_decode src/k6_pkg.sv tb/tb_decode.sv tb/decode.cpp > work/build.log 2>&1 || {
    tail -n 30 work/build.log
    exit 1
}
export PYTHON
printf '%s\n' table length stream rules vector | xargs -P "$JOBS" -I{} \
    "$PYTHON" tb/test_decode.py work/decode/Vtb_decode "${SEED:-1}" "${COUNT:-3000}" {}
echo "PASS: simulation"
