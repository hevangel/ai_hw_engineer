#!/usr/bin/env bash
# Builds and runs all tests of the K6-2, for both kinds of Model 8: the programs and benches of the K6 with GEN 1 and 2, the
# 3DNow! units alone against tb/threednow.h, 3DNow! programs, and the rules for what is new (tb/test_new.py).
# The host needs what ../amd_k6/scripts/run_sim.sh needs. It need not run 3DNow! instructions itself: tb/host3d.cpp does that.
# The bench of the self-test has no GEN: the arrays that it tests are the same (../amd_k6/scripts/run_sim.sh).
# SEED, COUNT, JOBS as there; GENS (default "1 2") chooses the kinds.
set -eu
cd "$(dirname "$0")/../../amd_k6"
. scripts/common.sh
python_packages
N=../amd_k6_2
W=$N/work
mkdir -p $W
export PYTHON SEED=${SEED:-1} COUNT=${COUNT:-3000}
"$PYTHON" $N/tb/rom.py $W/rom.cpp
g++ -m32 -static -O2 -I$N/tb -o $W/host3d $N/tb/host3d.cpp $W/rom.cpp
build() {   # name of the binary, of the bench, more options
    local out=$1 bench=$2
    shift 2
    verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O1 -y src -y $N/src "$@" \
        --Mdir "$W/$out" -o bench --top-module "tb_$bench" > "$W/build_$out.log" 2>&1 || { tail -n 30 "$W/build_$out.log"; exit 1; }
}
build 3dnow 3dnow -CFLAGS "-O2 -I$PWD/$N/tb" $N/tb/tb_3dnow.sv "$PWD/$N/tb/threednow.cpp" "$PWD/$W/rom.cpp"
$W/3dnow/bench
part() {   # GEN, part, test
    local gen=$1 b=$W/$2$1/bench count=$COUNT
    case $2 in
        real) count=$((COUNT / 6)) ;;
        x87 | mmx | now | branch) count=$((COUNT / 10)) ;;
        levels | tasks) count=$((COUNT / 3)) ;;
        core) [ "$3" ] && count=$((COUNT / 3)) ;;
    esac
    [ -d "$W/$2$1" ] || b=$W/core$1/bench
    export GEN=$gen
    case $2 in
        top) if [ "$gen" = 1 ]; then $b 80 spec/bsr.txt; else $b 8c "$N/spec/bsr.txt"; fi ;;
        biu) $b "$((SEED * 4 + $3))" "$((COUNT * 200))" "$gen" ;;
        x87) "$PYTHON" tb/test_x87.py "$b" "$SEED" "$count" ;;
        mmx) "$PYTHON" tb/test_x87.py "$b" "$SEED" "$count" --mmx ;;
        now) "$PYTHON" tb/test_x87.py "$b" "$SEED" "$count" --now "$W/host3d" ;;
        new) "$PYTHON" "$N/tb/test_new.py" "$b" ;;
        sys | segments | protect | switch | pins) "$PYTHON" "tb/test_$2.py" "$b" ;;
        real | levels | tasks | branch) "$PYTHON" "tb/test_$2.py" "$b" "$SEED" "$count" ;;
        *) "$PYTHON" "tb/test_$2.py" "$b" "$SEED" "$count" "$3" ;;
    esac > "$W/$2$3_$gen.log" 2>&1 && echo "PASS: $2 $3, GEN $gen" || { tail -n 20 "$W/$2$3_$gen.log"; echo "FAIL: $2 $3, GEN $gen"; return 1; }
}
export -f part
export N W
for gen in ${GENS:-1 2}; do
    for bench in decode exec core biu; do build $bench$gen $bench -GGEN=$gen src/k6_pkg.sv tb/tb_$bench.sv tb/$bench.cpp; done
    build top$gen k6 --public-flat-rw -GGEN=$gen +define+K6_2 -CFLAGS -DK6_2 src/k6_pkg.sv tb/tb_k6.sv tb/k6.cpp
done
for gen in ${GENS:-1 2}; do echo "$gen|top|"; done > $W/parts                   # the longest ones first
for gen in ${GENS:-1 2}; do
    for p in "decode table" "decode length" "decode stream" "decode rules" "decode vector" \
        "exec timing" "exec stream" "exec units" "exec ops" "core stream" "core smc" "core cache" "core vector" "core rules" \
        "biu 0" "biu 1" "biu 2" "biu 3" "real " "sys " "segments " "protect " "levels " "switch " "tasks " "pins " "new " "x87 " "mmx " "now " "branch "; do
        echo "$gen|${p% *}|${p#* }"
    done
done >> $W/parts
xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r g p t <<< "{}"; part "$g" "$p" "$t"' < $W/parts
echo "PASS: simulation"
