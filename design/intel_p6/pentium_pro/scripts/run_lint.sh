#!/usr/bin/env bash
# Lint every unit with all warnings.
set -eu
cd "$(dirname "$0")/.."
engine="src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv"
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_ooo $engine
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_mob src/p6_pkg.sv src/p6_mob.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_port0 src/p6_pkg.sv src/p6_alu.sv src/p6_div.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv src/p6_port0.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_port1 src/p6_pkg.sv src/p6_alu.sv src/p6_port1.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_bpu src/p6_pkg.sv src/p6_bpu.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_core $engine src/p6_mob.sv src/p6_alu.sv src/p6_div.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv src/p6_port0.sv src/p6_port1.sv \
    src/p6_bpu.sv src/p6_len.sv src/p6_predec.sv src/p6_ucode_pkg.sv src/p6_xlat.sv src/p6_urom.sv src/p6_fill.sv src/p6_decode.sv src/p6_icache.sv src/p6_fetch.sv src/p6_front.sv src/p6_tlb.sv src/p6_mmu.sv ../../intel_pentium/p5/src/p5_fpu_trans.sv ../../intel_pentium/p5/src/p5_fpu.sv src/p6_math.sv src/p6_msr.sv src/p6_sys.sv src/p6_core.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_mmu src/p6_pkg.sv src/p6_tlb.sv src/p6_mmu.sv
# The arithmetic of the Pentium's x87 unit, which has its own lint settings
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_fpx src/p6_pkg.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_l2 src/p6_l2.sv
verilator --lint-only -Wall --top-module p6_bus src/p6_bus.sv
echo "PASS: lint"
