#!/usr/bin/env bash
# Generic synthesis of each finished unit. Fails on latches, loops and undriven nets.
# p6_core is checked with its units as black boxes, since each has its own run.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
# Keep all synthesis inputs below the working directory for WASI builds.
cp ../../intel_pentium/p5/src/p5_fpu_pkg.sv work/p5_fpu_pkg.sv
cp ../../intel_pentium/p5/src/p5_fpu{,_trans}.sv work/
cat > work/synth_one.sh <<'S'
top=$1; box=; simplify='opt_expr; opt_clean'
# Propagate the tied-off Pentium issue ports and merge duplicate arithmetic
# before building the bit-level connectivity graph for check.
[ "$top" != p6_math ] || simplify='opt -fast; opt_merge -share_all; opt_clean'
[ "$top" != p6_math ] && [ "$top" != p6_sys ] || box="work/p5_fpu_pkg.sv work/p5_fpu_trans.sv work/p5_fpu.sv"
[ "$top" != p6_fpx ] && [ "$top" != p6_port0 ] || box=work/p5_fpu_pkg.sv
[ "$top" != p6_core ] && [ "$top" != p6_chip ] || box="work/p5_fpu_pkg.sv work/p5_fpu_trans.sv work/p5_fpu.sv"
[ "$top" != p6_chip ] || box="$box --blackboxed-module p6_core --blackboxed-module p6_l2 --blackboxed-module p6_bus"
[ "$top" != p6_sys ] || box="$box --blackboxed-module p6_math"
[ "$top" != p6_core ] || for m in p6_sys p6_mmu p6_bpu p6_fetch p6_icache p6_front p6_ooo p6_port0 p6_port1 p6_mob; do box="$box --blackboxed-module $m"; done
${YOSYS:-yosys} -Q -p "read_slang --threads 1 --top $top $box -y src src/p6_pkg.sv src/$top.sv; hierarchy -check -top $top;
    select -assert-none p:*; $simplify; check -assert; select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr;
    memory_collect; opt_clean; stat" > work/synth_$top.log 2>&1 || { tail -n 20 work/synth_$top.log; exit 1; }
echo "PASS: synthesis of $top"
S
# The x87 assist alone needs about 7 GiB during check. Run it separately.
tops=(${TOPS:-p6_front p6_ooo p6_bpu p6_mob p6_port0 p6_port1 p6_len p6_predec p6_icache p6_fetch p6_mmu p6_mca p6_msr p6_math p6_sys p6_fpx p6_l2 p6_bus p6_core p6_chip})
for unit in "${tops[@]}"; do
    if [[ "$unit" != p6_math ]]; then echo "$unit"; fi
done | xargs -r -P 2 -L1 sh work/synth_one.sh
if [[ " ${tops[*]} " == *" p6_math "* ]]; then sh work/synth_one.sh p6_math; fi
