#!/usr/bin/env bash
# Builds and runs the tests of the decoders (test_decode.py), of the integer core behind them (test_core.py), and of both
# with load/store unit, caches and translation (test_l1.py; `l1-real` and `l1-tables` are its parts with these names).
# SEED and COUNT (random programs) may be set. PART: only these parts.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
mkdir -p work
build() {
    verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 \
        -y src -y tb --Mdir "work/$1" --top-module "tb_$1" src/k7_pkg.sv "tb/tb_$1.sv" "tb/$1.cpp" > "work/build_$1.log" 2>&1 ||
        { tail -n 30 "work/build_$1.log"; exit 1; }
}
DECODE="map stream rate integer x87 table rules" CORE="tables latency throughput random misses faults real"
L1="timing sizes flat paging pae code aliases"             # with load/store unit, caches and translation
PART=${PART:-$CORE $DECODE $L1 l1-tables l1-real}
list=
for p in $PART; do
    bench=decode
    case " $CORE " in *" $p "*) bench=core ;; esac
    case " $L1 " in *" $p "*) bench=l1 ;; esac
    case $p in l1-*) bench=l1 ;; esac
    list="$list$bench ${p#l1-}
"
done
for bench in decode core l1; do case "$list" in *"$bench "*) build $bench ;; esac; done
export PYTHON SEED=${SEED:-1} COUNT=${COUNT:-2000}
printf '%s' "$list" | xargs -P "$JOBS" -L1 \
    sh -c '"$PYTHON" "tb/test_$1.py" "work/$1/Vtb_$1" "$SEED" "$COUNT" "$2"' -
