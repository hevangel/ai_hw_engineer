#!/usr/bin/env bash
# Block tests. SEEDS random programs for the out-of-order engine (default 9).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
opt="--binary -j 2 -O3 --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style --timing"
engine="src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv"
verilator $opt --top-module tb_ooo --Mdir work/ooo $engine tb/tb_ooo.sv > work/build_ooo.log 2>&1 & a=$!
verilator $opt --top-module tb_bpu --Mdir work/bpu src/p6_pkg.sv src/p6_bpu.sv tb/tb_bpu.sv > work/build_bpu.log 2>&1 & b=$!
wait $a; wait $b
verilator $opt --top-module tb_fetch --Mdir work/fetch src/p6_pkg.sv src/p6_len.sv src/p6_predec.sv src/p6_fetch.sv tb/p6_predec_ref.sv tb/tb_fetch.sv > work/build_fetch.log 2>&1 & pids=$!
for v in "mob" "mob_mshr1 -GMSHR=1" "mob_nofwd -GFORWARD=0"; do
    set -- $v; d=$1; shift
    verilator $opt --top-module tb_mob --Mdir work/$d "$@" $engine src/p6_mob.sv tb/tb_mob.sv > work/build_$d.log 2>&1 & pids="${pids:-} $!"
done
verilator $opt --top-module tb_mtrr --Mdir work/mtrr_unit src/p6_pkg.sv src/p6_mtrr.sv tb/tb_mtrr.sv > work/build_mtrr_unit.log 2>&1
work/mtrr_unit/Vtb_mtrr
verilator $opt --top-module tb_mca --Mdir work/mca_unit src/p6_mca.sv tb/tb_mca.sv > work/build_mca_unit.log 2>&1
work/mca_unit/Vtb_mca
verilator $opt --top-module tb_mp --Mdir work/mp_unit src/p6_pkg.sv src/p6_mp.sv tb/tb_mp.sv > work/build_mp_unit.log 2>&1
work/mp_unit/Vtb_mp
for depth in 1 4; do
    verilator $opt --top-module tb_bus -GIOQ=$depth --Mdir work/bus$depth src/p6_bus.sv tb/tb_bus.sv > work/build_bus$depth.log 2>&1
    work/bus$depth/Vtb_bus
done
verilator $opt --top-module tb_l2_bus --Mdir work/l2_bus src/p6_l2.sv src/p6_bus.sv tb/tb_l2_bus.sv > work/build_l2_bus.log 2>&1
work/l2_bus/Vtb_l2_bus
verilator $opt --top-module tb_l2_admit --Mdir work/l2_admit src/p6_l2.sv tb/tb_l2_admit.sv > work/build_l2_admit.log 2>&1
work/l2_admit/Vtb_l2_admit
# The second-level cache, also with two sets, which are always full
verilator $opt --top-module tb_l2 --Mdir work/l2 src/p6_l2.sv tb/tb_l2.sv > work/build_l2.log 2>&1
verilator $opt --top-module tb_l2 --Mdir work/l2_small -GSETS=2 src/p6_l2.sv tb/tb_l2.sv > work/build_l2_small.log 2>&1
seq 1 "${SEEDS:-9}" | xargs -P 3 -I{} sh -c 'for d in l2 l2_small; do work/$d/Vtb_l2 +seed={} > work/${d}_{}.log; r=$?; grep "PASS\|FAIL" work/${d}_{}.log; [ $r = 0 ] || exit 1; done'
# The x87 unit against vectors from the processor this runs on
gcc -O1 -w -o work/fp_vectors tb/fp_vectors.c
verilator $opt --top-module tb_fpx --Mdir work/fpx src/p6_pkg.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv tb/tb_fpx.sv > work/build_fpx.log 2>&1
gcc -O1 -no-pie -mno-red-zone -w -o work/alu_vectors tb/alu_vectors.c
verilator $opt --top-module tb_exec --Mdir work/exec src/p6_pkg.sv src/p6_alu.sv src/p6_div.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv src/p6_port0.sv src/p6_port1.sv tb/tb_exec.sv > work/build_exec.log 2>&1 & pids="$pids $!"
verilator $opt --top-module tb_ooo --Mdir work/ooo_inorder -GINORDER=1 $engine tb/tb_ooo.sv > work/build_ooo_inorder.log 2>&1 & pids="$pids $!"
# A reservation station of five entries, which is full most of the time
verilator $opt --top-module tb_ooo --Mdir work/ooo_small -GRS_N=5 $engine tb/tb_ooo.sv > work/build_ooo_small.log 2>&1 & pids="$pids $!"
for p in $pids; do wait $p; done
work/fp_vectors 1000000 > work/fp.txt
work/fpx/Vtb_fpx | grep -v '^- '
work/fp_vectors 1000000 unmasked > work/fp_unmasked.txt
work/fpx/Vtb_fpx +file=work/fp_unmasked.txt | grep -v '^- '
# Integer units against vectors from the processor this runs on
work/alu_vectors 1000000 > work/alu.txt
work/exec/Vtb_exec | grep -v '^- '
work/bpu/Vtb_bpu | grep -v '^- '
# Fetch unit and length decoder against a sequential model
verilator $opt --top-module tb_mmu --Mdir work/mmu src/p6_pkg.sv src/p6_tlb.sv src/p6_mmu.sv tb/tb_mmu.sv > work/build_mmu.log 2>&1
seq 1 "${SEEDS:-9}" | xargs -P 3 -I{} sh -c 'work/mmu/Vtb_mmu +seed={} > work/mmu_{}.log; r=$?; grep "PASS\|FAIL" work/mmu_{}.log; exit $r'
seq 1 "${SEEDS:-9}" | xargs -P 3 -I{} sh -c 'work/fetch/Vtb_fetch +seed={} > work/fetch_{}.log; r=$?; grep "PASS\|FAIL" work/fetch_{}.log; exit $r'
work/ooo/Vtb_ooo +mode=1 | grep -v '^- '
echo "In program order:"; work/ooo_inorder/Vtb_ooo +mode=1 | grep -v '^- '
work/mob/Vtb_mob +mode=1 | grep -v '^- '
echo "One line fetched at a time:"; work/mob_mshr1/Vtb_mob +mode=1 | grep -v '^- '
echo "Without store forwarding:"; work/mob_nofwd/Vtb_mob +mode=1 | grep -v '^- '
seq 1 "${SEEDS:-9}" | xargs -P 3 -I{} sh -c 'work/ooo/Vtb_ooo +seed={} +n=300000 > work/ooo_{}.log; r=$?; grep "PASS\|FAIL" work/ooo_{}.log; exit $r'
seq 1 3 | xargs -P 3 -I{} sh -c 'work/ooo_small/Vtb_ooo +seed={} +n=300000 > work/ooo_small_{}.log; r=$?; grep "PASS\|FAIL" work/ooo_small_{}.log; exit $r'
# Memory: one processor, then a second one that writes the same lines
seq 1 "${SEEDS:-9}" | xargs -P 4 -I{} sh -c 'for x in "" +agent; do work/mob/Vtb_mob +seed={} +n=200000 $x > work/mob_{}$x.log; r=$?; grep "PASS\|FAIL" work/mob_{}$x.log; [ $r = 0 ] || exit 1; done'
echo "PASS: block tests"
