#!/usr/bin/env bash
# The core against the Unicorn emulator, instruction by instruction: random
# programs of tb/gen_p6.py and the C programs of tb/bench; micro-op counts
# and clocks (tb/test_front.py); programs with paging (tb/test_paging.sh) with exceptions (tb/test_exc.sh) with real-mode segments (tb/test_real.sh) and with x87 instructions (tb/test_fp.sh); every opcode against the reference decoder (tb/tb_decode.sv). Then the C programs with single features off.
#   PROGRAMS  random programs per operand size and memory model (default 60)
#   PAGED     programs of each kind with paging (default 30)
#   EXC       programs with exceptions, flat and with paging (default 100 each)
# Needs python with unicorn 2.1.4 and keystone 0.9.2, and gcc -m32.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/prog
# The decoders against the first, direct description of the micro-ops
verilator --binary -j 4 -O3 --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps --top-module tb_decode --Mdir work/decode src/p6_pkg.sv src/p6_ucode_pkg.sv \
    src/p6_xlat.sv src/p6_urom.sv src/p6_fill.sv src/p6_decode.sv tb/p6_flow_ref.sv tb/tb_decode.sv > work/build_decode.log 2>&1
work/decode/Vtb_decode +n=${DECODE:-100} > work/decode.log || true
grep "PASS" work/decode.log || { grep -A9 "FAIL" work/decode.log; exit 1; }
printf '%s\n' "core" "nobp -GBP=0" "dec1 -GDECODERS=1" "inorder -GINORDER=1" "nofwd -GFORWARD=0" "block -GMSHR=1" "nol2 -GL2=0" "bus -GBUS=1" | JOBS=2 xargs -P 2 -L1 bash scripts/build_core.sh
python tb/test_protection.py work/core/lockstep
python tb/test_protection.py work/bus/lockstep
# one VARIANT SEED MODE OPTIONS...
cat > work/one.sh <<'S'
v=$1; s=$2; m=$3; shift 3; f=work/prog/$v-$s-$m
python tb/gen_p6.py $s 1500 $m $f.bin && timeout 120 work/$v/lockstep "$@" $f.bin > $f.log 2>&1 && rm $f.bin || { cat $f.log; exit 1; }
S
# The front end is measured on the core alone: it counts the lines read
python tb/test_front.py work/nol2/lockstep work/front > work/front.log & front=$!
bash tb/test_paging.sh work/core/lockstep ${PAGED:-30} > work/paging.log 2>&1 & paging=$!
bash tb/test_exc.sh work/core/lockstep ${EXC:-100} > work/exc.log 2>&1 & exc=$!
bash tb/test_real.sh work/core/lockstep ${REAL:-200} > work/real.log 2>&1 & real=$!
bash tb/test_fp.sh work/core/lockstep ${FP:-200} > work/fpp.log 2>&1 & fpp=$!
n=${PROGRAMS:-60}
{
    for m in 16 32; do
        for s in $(seq 1 $n); do echo "core $s $m"; echo "core $((s + 1000)) $m -r $s"; done
        for v in nobp dec1 inorder nofwd block nol2 bus; do for s in $(seq 2001 $((2000 + n / 5))); do echo "$v $s $m -r $s"; done; done
    done
} > work/jobs.txt
xargs -P "${JOBS:-3}" -L1 sh work/one.sh < work/jobs.txt
echo "PASS: $(wc -l < work/jobs.txt) random programs in lockstep"
wait $paging || { cat work/paging.log; exit 1; }
grep "PASS" work/paging.log
wait $exc || { cat work/exc.log; exit 1; }
grep "PASS" work/exc.log
wait $real || { cat work/real.log; exit 1; }
grep "PASS" work/real.log
wait $fpp || { cat work/fpp.log; exit 1; }
grep "PASS" work/fpp.log
wait $front || { grep "FAIL" work/front.log; exit 1; }
grep "clocks\|PASS\|mispred" work/front.log
# Each compiled program ends in WBINVD. Allow the 2048-set scan and
# writeback of the 64 KiB WALK working set before the final HLT.
names=$(python tb/bench/images.py work/bench)
for v in core nobp dec1 inorder nofwd block nol2 bus; do for b in $names; do echo "$v $b"; done; done |
    xargs -P "${JOBS:-4}" -L1 sh -c 'timeout 300 work/$0/lockstep -l 20 -stall 30000 work/bench/$1.bin > work/bench/$1.$0.log || { cat work/bench/$1.$0.log; exit 1; }'
echo "Clocks of the C programs, memory answers after 20 clocks:"
{
    echo "variant $names"
    for v in core nobp dec1 inorder nofwd block nol2 bus; do echo "$v $(for b in $names; do grep -o '[0-9]* clocks' work/bench/$b.$v.log | cut -d' ' -f1; done | tr '\n' ' ')"; done
} | awk '{ for (i = 1; i <= NF; i++) printf "%-9s", $i; print "" }'
echo "PASS: core"
