# Sources of p5_cpu in compile order, for the scripts in this folder.
# shellcheck shell=sh disable=SC2034
P5_CPU_SRC="src/p5_pkg.sv src/p5_d1.sv src/p5_uop.sv src/p5_agu.sv src/p5_btb.sv src/p5_prefetch.sv
    src/p5_x86_alu.sv src/p5_tlb.sv src/p5_mmu.sv src/p5_fpu_pkg.sv src/p5_fpu_trans.sv src/p5_fpu.sv src/p5_perf.sv src/p5_apic.sv src/p5_core.sv
    src/p5_dcache.sv src/p5_biu.sv src/p5_cpu.sv"
