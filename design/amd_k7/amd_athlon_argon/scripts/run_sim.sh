#!/usr/bin/env bash
# Builds and runs the tests of the decoders (test_decode.py), of the integer core behind them (test_core.py), and of both
# with load/store unit, caches, write buffers, L2 and translation (test_l1.py; `l1-real` and `l1-tables` are its parts with
# these names; `small`: with an L2 of 16 sets), and of the memory types and write buffers alone (test_types.py).
# `bus-*`: test_l1.py again, with the bus unit and a model of the system at its pins (bus.h), one simulator for both programs.
# SEED and COUNT (random programs) may be set. PART: only these parts.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
mkdir -p work
build() {
    local b=${1%-small} define=
    [ "$1" = "$b" ] || define=-DL2_SMALL
    [ $b != bus ] || { b=l1; define="$define -DBUS -CFLAGS -DBUS"; }
    verilator --cc --exe --build -j "$JOBS" -O3 $define -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 \
        -y src -y tb --Mdir "work/$1" --top-module "tb_$b" src/k7_pkg.sv "tb/tb_$b.sv" "tb/$b.cpp" > "work/build_$1.log" 2>&1 ||
        { tail -n 30 "work/build_$1.log"; exit 1; }
}
DECODE="map stream rate integer x87 table rules" CORE="tables latency throughput random misses faults real"
L1="timing sizes flat paging pae code aliases types"       # with load/store unit, caches and translation
TYPES="registers page combine commands check"              # memory types, write buffers, check bits
BUS="bus-flat bus-share bus-order bus-types bus-paging bus-pae bus-code bus-aliases bus-small bus-real"
PART=${PART:-$CORE $DECODE $TYPES $L1 small l1-tables l1-real $BUS}
list=
for p in $PART; do
    bench=decode
    case " $CORE " in *" $p "*) bench=core ;; esac
    case " $L1 " in *" $p "*) bench=l1 ;; esac
    case " $TYPES " in *" $p "*) bench=types ;; esac
    case $p in l1-*) bench=l1 ;; small) bench=l1-small ;; bus-small) bench=bus-small ;; bus-*) bench=bus ;; esac
    p=${p#bus-}
    list="$list$bench ${p#l1-}
"
done
for bench in decode core types l1 l1-small bus bus-small; do case "
$list" in *"
$bench "*) build $bench ;; esac; done
export PYTHON SEED=${SEED:-1} COUNT=${COUNT:-2000}
printf '%s' "$list" | xargs -P "$JOBS" -L1 \
    sh -c 'b=${1%-small}; [ $b != bus ] || b=l1; "$PYTHON" "tb/test_$b.py" "work/$1/Vtb_$b" "$SEED" "$COUNT" "$2"' -
