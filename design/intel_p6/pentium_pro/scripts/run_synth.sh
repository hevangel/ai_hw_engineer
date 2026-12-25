#!/usr/bin/env bash
# Generic synthesis of each finished unit. Fails on latches, loops and undriven nets.
# p6_core is checked with its units as black boxes, since each has its own run.
# p6_front takes about six minutes and 6 GB, so at most two run at a time.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
cat > work/synth_one.sh <<'S'
top=$1; box=
[ "$top" != p6_core ] || for m in p6_bpu p6_fetch p6_icache p6_front p6_ooo p6_port0 p6_port1 p6_mob; do box="$box --blackboxed-module $m"; done
${YOSYS:-yosys} -Q -p "read_slang --threads 1 --top $top $box -y src src/p6_pkg.sv src/$top.sv; hierarchy -check -top $top;
    proc; opt_expr; opt_clean; check -assert; select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr;
    memory_collect; opt_clean; stat" > work/synth_$top.log 2>&1 || { tail -n 20 work/synth_$top.log; exit 1; }
echo "PASS: synthesis of $top"
S
printf '%s\n' ${TOPS:-p6_front p6_ooo p6_bpu p6_mob p6_port0 p6_port1 p6_predec p6_icache p6_fetch p6_core} | xargs -P 2 -L1 sh work/synth_one.sh
