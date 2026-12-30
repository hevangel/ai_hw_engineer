#!/usr/bin/env bash
# Generic synthesis of each finished unit. Fails on latches, loops and undriven nets.
# p6_core is checked with its units as black boxes, since each has its own run.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
# Keep all synthesis inputs below the working directory for WASI builds.
cp ../../intel_pentium/p5/src/p5_fpu_pkg.sv work/p5_fpu_pkg.sv
cp ../../intel_pentium/p5/src/p5_fpu{,_trans}.sv work/
# The x87 assist alone needs about 7 GiB during check. Run it separately.
tops=(${TOPS:-p6_front p6_ooo p6_bpu p6_mob p6_port0 p6_port1 p6_len p6_predec p6_icache p6_fetch p6_mmu p6_apic p6_mtrr p6_mca p6_msr p6_math p6_sys p6_fpx p6_l2 p6_bus p6_mp p6_core p6_chip})
for unit in "${tops[@]}"; do
    if [[ "$unit" != p6_math ]]; then echo "$unit"; fi
done | xargs -r -P 2 -L1 sh scripts/synth_one.sh
if [[ " ${tops[*]} " == *" p6_math "* ]]; then sh scripts/synth_one.sh p6_math; fi
