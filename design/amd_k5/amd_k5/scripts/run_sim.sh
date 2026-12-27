#!/usr/bin/env bash
# All simulations except the PC board: system programs, pins, functional
# redundancy checking, random programs against Unicorn, x87 against the host
# processor, transcendental accuracy, the protection cases and instruction timing.
#
#   run_sim.sh [SEEDS]     random programs of each kind (default 8)
#
# The host must be an x86 processor (x87 comparison). See scripts/common.sh
# for the environment variables.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
seeds=${1:-8}
python_packages
logs=work/logs
mkdir -p $logs work/system work/random
programs="arch events debug vm fpu fpuirq cache k5isa k5page k5fault k5cache k5icache k5smc k5dma k5irq k5order k5lock k5pins"
# A file, because a variable set behind a pipe is lost
failed=$logs/failed
rm -f "$failed"

echo "--- building"
pids=()
OPT=-O2 build lockstep lockstep & pids+=($!)
build timing lockstep -DK5_DEBUG & pids+=($!)
build privilege privilege & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
pids=()
build pins pins -DK5_FAULTS & pids+=($!)
build frc pins -DK5_CHECKER -CFLAGS -DK5_CHECKER & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
for pair in "0 1" "2 3"; do
    pids=()
    for model in $pair; do build "system$model" system -DK5_DEBUG "-DK5_MODEL=$model" -CFLAGS "-DK5_MODEL=$model" & pids+=($!); done
    for pid in "${pids[@]}"; do wait "$pid"; done
done
for model in 0 1 2 3; do
    for program in $programs; do echo "$program work/system/$model/$program $model"; done
done | xargs -P "$JOBS" -L 1 "$PYTHON" tb/test_system.py

# run NAME: commands on standard input as "label|command"; each must print PASS
run() {
    local log=$logs/$1.log count
    xargs -P "$JOBS" -d '\n' -I{} bash -c 'line=$1; out=$(timeout 300 bash -c "${line#*|}" 2>&1 | tail -n 4 | tr "\n" " "); echo "${line%%|*}: $out"' _ {} > "$log"
    count=$(grep -c PASS "$log" || true)
    grep -v PASS "$log" | cut -c 1-300 || true
    echo "$1: $count of $(wc -l < "$log") pass"
    [ "$count" -eq "$(wc -l < "$log")" ] || echo "$1" >> "$failed"
}

# These count line states, which snoops of their code change.
quiet() { case $1 in cache|k5cache) echo -nocode ;; esac; }
for program in $programs; do
    for bus in "-w 0" "-w 5" "-r 3" "-wt" "-ratio 2 1 -r 4" "-ratio 7 4" "-snoop -r 5" "-boff -r 6" "-hold -snoop -r 7" \
               "-boff -snoop -hold -r 8" "-ratio 2 1 -boff -snoop -hold -wt -r 9"; do
        case $program$bus in *cache*-wt*) continue ;; esac      # these programs count write-back bursts
        echo "$program $bus|work/sim/system1/Vtb_k5 work/system/1/$program $bus $(quiet $program) -n 2500000"
    done
done | run system-model-1
# NA# and EWBE# at random times
for program in $programs; do
    for bus in "-na -r 3" "-na -ewbe -r 5" "-na -ratio 2 1 -r 4" "-na -ewbe -snoop -r 7" "-na -ewbe -snoop -boff -hold -r 8" \
               "-na -ewbe -boff -r 9 -ratio 7 4" "-ewbe -w 0" "-na -ewbe -snoop -hold -w 1"; do
        echo "$program $bus|work/sim/system1/Vtb_k5 work/system/1/$program $bus $(quiet $program) -n 2500000"
    done
done | run system-pipelined
for seed in $(seq 201 $((200 + 3 * seeds))); do
    for program in k5smc k5dma k5order; do echo "$program $seed|work/sim/system1/Vtb_k5 work/system/1/$program -snoop $([ $program = k5order ] && echo -boff) -na -ewbe -r $seed -n 2500000"; done
done | run code-snoop
for model in 0 2 3; do
    for program in $programs; do echo "model $model $program|work/sim/system$model/Vtb_k5 work/system/$model/$program -r 3 -na -ewbe -n 2500000"; done
done | run system-other-models
for bus in "-snoop" "-snoop -boff -hold" "-snoop -ratio 7 4" "-snoop -ratio 2 1"; do
    for seed in $(seq 101 $((100 + 5 * seeds))); do
        echo "$bus $seed|work/sim/system1/Vtb_k5 work/system/1/k5icache $bus -r $seed -n 1200000"
    done
done | run icache-snoop
{ for part in reset tap bist0 bist1 bist2; do echo "$part|work/sim/pins/Vtb_k5 $part"; done
  echo "checker|work/sim/frc/Vtb_k5 frc"; } | run pins
for bus in "-w 0" "-r 3" "-ratio 2 1" "-ratio 7 4 -r 2"; do
    for bits in 16 32; do
        for seed in $(seq 900 $((899 + seeds))); do
            image="work/random/$bits-$seed-${bus// /}.bin"
            echo "$bits $seed $bus|$PYTHON tb/gen_int.py $seed 4000 $bits $image && work/sim/lockstep/Vtb_k5 -n 200000 $bus $image"
        done
    done
done | run lockstep
check() {   # name, text of a good result, command
    local name=$1 good=$2
    shift 2
    if "$@" > "$logs/$name.log" 2>&1 && grep -q -- "$good" "$logs/$name.log"; then echo "$name: $(tail -n 1 "$logs/$name.log")"
    else tail -n 20 "$logs/$name.log"; echo "$name: FAIL"; echo "$name" >> "$failed"; fi
}
check x87 "$((5 * seeds)) of $((5 * seeds)) programs match" "$PYTHON" tb/test_x87.py work/sim/lockstep/Vtb_k5 work/x87 1 $((5 * seeds)) --ops 400 --jobs "$JOBS"
check x87-short "$((50 * seeds)) of $((50 * seeds)) programs match" "$PYTHON" tb/test_x87.py work/sim/lockstep/Vtb_k5 work/x87 1001 $((50 * seeds)) --ops 40 --jobs "$JOBS"
check x87-functions "$((50 * seeds)) of $((50 * seeds)) programs match" "$PYTHON" tb/test_x87.py work/sim/lockstep/Vtb_k5 work/x87 5001 $((50 * seeds)) --ops 40 --trans --jobs "$JOBS"
check transcendentals ", 0 wrong" "$PYTHON" tb/test_trans.py work/sim/lockstep/Vtb_k5 work/trans 1 $((250 * seeds)) --jobs "$JOBS"
# The protection cases of the 486 and Pentium cores
cases=../../i486_reference/tb/privilege
for random in "" 1 2; do
    for module in "base32.s cases32" "base32.s cases_debug" "base16.s cases16" "base32.s casesp5"; do
        set -- $module
        K5_RANDOM=$random check "privilege-$2${random:+-random$random}" " 0 mismatch, 0 open" "$PYTHON" $cases/run_cases.py "work/privilege/$2" "$1" "$2" k5=work/sim/privilege/Vtb_k5:p5
    done
done
check timing ", 0 unexpected" "$PYTHON" tb/test_timing.py work/sim/timing/Vtb_k5 work/timing
[ ! -e "$failed" ] || { echo "FAIL: simulation: $(paste -sd " " "$failed")"; exit 1; }
echo "PASS: simulation"
