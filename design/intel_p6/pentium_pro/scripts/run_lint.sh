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
. scripts/core_sources.sh
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_core $src
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_chip -GL2_KB=512 $src src/p6_mp.sv src/p6_chip.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_mmu src/p6_pkg.sv src/p6_tlb.sv src/p6_mmu.sv
# The arithmetic of the Pentium's x87 unit, which has its own lint settings
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_fpx src/p6_pkg.sv ../../intel_pentium/p5/src/p5_fpu_pkg.sv src/p6_fpx.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_l2 src/p6_l2.sv
verilator --lint-only -Wall --top-module p6_bus src/p6_bus.sv
echo "PASS: lint"
