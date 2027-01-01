#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
"${YOSYS:-yosys}" -Q -p 'read_slang --threads 1 --top p2_mmx_exec src/p2_mmx_alu.sv src/p2_mmx_exec.sv
proc; opt; check -assert
synth -noabc -top p2_mmx_exec
check -assert
stat' >work/synth.log
tail -24 work/synth.log

# Stage dependencies inside the WASI working tree, as in the Pro build.
cd ../pentium_pro
mkdir -p work/p2-synth
cp ../../intel_pentium/p5/src/p5_fpu{_pkg,_trans,}.sv work/p2-synth/
cp ../pentium_ii/src/p2_mmx_{alu,exec}.sv work/p2-synth/
for block in p6_alu p6_front p6_sys p6_mob p6_icache; do
    params=
    if [[ $block == p6_icache ]]; then params=-GSETS=128; fi
    log="work/p2-synth/$block.log"
    "${YOSYS:-yosys}" -Q -p "read_slang --threads 1 --top $block $params -DPENTIUM_II --blackboxed-module p6_math -y src src/p6_pkg.sv src/p6_ucode_pkg.sv work/p2-synth/p5_fpu_pkg.sv work/p2-synth/p5_fpu_trans.sv work/p2-synth/p5_fpu.sv work/p2-synth/p2_mmx_alu.sv work/p2-synth/p2_mmx_exec.sv src/$block.sv
        hierarchy -check -top $block
        select -assert-none p:*
        opt_expr; opt_clean; check -assert
        select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr
        memory_collect; opt_clean; stat" >"$log" 2>&1 || { tail -20 "$log"; exit 1; }
    echo "PASS integrated RTL synthesis check for $block"
done
