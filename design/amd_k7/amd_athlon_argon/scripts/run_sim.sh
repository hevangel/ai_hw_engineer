#!/usr/bin/env bash
# Builds and runs the tests of the decoders (test_decode.py), of the integer core behind them (test_core.py), and of both
# with load/store unit, caches, write buffers, L2 and translation (test_l1.py; `l1-real` and `l1-tables` are its parts with
# these names; `small`: with an L2 of 16 sets), and of the memory types and write buffers alone (test_types.py).
# `rm-*`: test_real.py, the microcode in real mode; `bus-rm-*`: the same with the bus.
# `prot-*`: test_prot.py, protected mode, tasks, V86 mode and fast system calls; `bus-prot-*`: the same with the bus.
# `ev-I/N`: test_events.py, each Nth rule: interrupts, debugging, SMM, CPUID, MSRs, machine check, LOCK; `bus-ev-*`: the same with the bus.
# `fpu-*`: test_fpu.py, the floating-point unit against the x87 of this computer; COUNT times 100 instructions each.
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
REAL="rm-rules rm-speed rm-mixed rm-vector rm-strings rm-faults rm-ports rm-steps"
BUS_REAL="bus-rm-rules bus-rm-mixed bus-rm-vector bus-rm-strings bus-rm-faults bus-rm-ports bus-rm-steps"
EVENTS="ev-0/8 ev-1/8 ev-2/8 ev-3/8 ev-4/8 ev-5/8 ev-6/8 ev-7/8"
BUS_EVENTS="bus-ev-0/8 bus-ev-1/8 bus-ev-2/8 bus-ev-3/8 bus-ev-4/8 bus-ev-5/8 bus-ev-6/8 bus-ev-7/8"
FPU="fpu-latency fpu-random-0 fpu-random-1 fpu-random-2 fpu-random-3"
PROT="prot-cases prot-calls prot-segments prot-switch prot-levels prot-tasks"
BUS_PROT="bus-prot-cases bus-prot-calls bus-prot-switch bus-prot-levels bus-prot-tasks bus-small-prot-cases bus-small-prot-calls bus-small-prot-switch"
PART=${PART:-$CORE $DECODE $TYPES $L1 small l1-tables l1-real $REAL $BUS $BUS_REAL $PROT $BUS_PROT $EVENTS $BUS_EVENTS $FPU}
list=
for p in $PART; do
    bench=decode
    case " $CORE " in *" $p "*) bench=core ;; esac
    case " $L1 " in *" $p "*) bench=l1 ;; esac
    case " $TYPES " in *" $p "*) bench=types ;; esac
    case $p in l1-*|rm-*|prot-*|ev-*) bench=l1 ;; small) bench=l1-small ;; bus-small*) bench=bus-small ;; bus-*) bench=bus ;; fpu-*) bench=x87 ;; esac
    p=${p#bus-}; [ "$p" = small ] || p=${p#small-}
    test=${bench%-small}
    [ $test != bus ] || test=l1
    case $p in rm-*) test=real p=${p#rm-} ;; prot-*) test=prot p=${p#prot-} ;; ev-*) test=events p=${p#ev-} ;; fpu-*) test=fpu p=${p#fpu-} ;; esac
    list="$list$bench $test ${p#l1-}
"
done
for bench in x87 decode core types l1 l1-small bus bus-small; do case "
$list" in *"
$bench "*) build $bench ;; esac; done
export PYTHON SEED=${SEED:-1} COUNT=${COUNT:-2000}
printf '%s' "$list" | xargs -P "$JOBS" -L1 \
    sh -c 'b=${1%-small}; [ $b != bus ] || b=l1; JOBS=1 "$PYTHON" "tb/test_$2.py" "work/$1/Vtb_$b" "$SEED" "$COUNT" "$3"' -
