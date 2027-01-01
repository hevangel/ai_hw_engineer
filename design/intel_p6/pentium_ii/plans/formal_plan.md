# Combinational properties

Use Yosys SAT with unconstrained 64-bit operands and fixed opcodes.
Prove low and high interleave order, byte wraparound and signed and
unsigned byte clamps against widened mathematical comparisons. Require
valid for each property. Cover both saturation directions with real
instruction vectors. Other operations rely on native differential tests.

The retirement proof leaves opcode, operands, ModR/M, flags and
retirement unconstrained. Check that rejected instructions and faults
cannot request memory, and that no blocked or cancelled operation alters
the x87 environment or writes a destination. Successful operations clear
TOP, update empty bits and write exactly one destination except EMMS.
The proof relies on recognized for opcode legality, checked separately
in simulation. It does not model pipeline ordering.

The SL264 CPUID checks elaborate the default member configuration and
cut all MSR state. Three SAT queries require the full result bus and
no #GP for leaf 1 with both APIC states and for leaf 2. The expected
mask includes MMX and SEP. The [Pro proof](../../pentium_pro/scripts/prove_cpuid.sh)
checks both Pro L2 capacities without defining PENTIUM_II. The proofs
do not inspect the cache arrays or the reset register file.

Run `YOSYS=yowasp-yosys bash ../pentium_pro/scripts/prove_l2_admit.sh`
with unconstrained L2 advance. Check that an idle edge preserves
arbitration priority and suppresses admissions, L1 probes, fill
delivery, miss issue and writeback issue. This two-step check starts
from arbitrary state and does not prove eventual progress.

Run `scripts/prove_sep.sh` for 24 checks of the SYSENTER MSR decoder.
For each index and each of RDMSR and WRMSR, require #GP exactly at
CPL 1, 2 and 3 with arbitrary operands and register state. Guest
programs check committed state, fault frames and control flow.
