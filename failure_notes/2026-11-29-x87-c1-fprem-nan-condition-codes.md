# 2026-11-29 — 80387: C1 not cleared by numeric instructions; FPREM changed C0/C2/C3 for NaN operands; FLDCW kept reserved bits

**Design:** `design/intel_8087` (shared x87 controller), built as the 80387 (`VARIANT = 2`).
**Found by:** the 80386 lockstep trace bench with the 80387 attached to the 386 core (`design/intel_80386/intel_80386dx/tb/tb_trace.cpp`). It ran `FPUTEST.COM` and Lua against Bochs's FPU; all three findings were then confirmed on the build host's x87.

## What broke

1. **C1 was left over from earlier instructions.** An instruction that does not itself set C1 left it at its previous value. Examples: FLD, FXCH, FCHS, FABS, the compares and FFREE.
   - The 80387, the host x87 and Bochs all clear C1 for every numeric instruction unless it sets C1 (round-up, stack fault, sign).
   - Only the control instructions keep it: FNOP, FLDCW, FSTCW, FSTSW, FSTENV, FLDENV, FSAVE/FRSTOR, FCLEX and the FENI/FDISI/FSETPM no-ops.
   - First failing step: `FLD m32` after an `FMULP` that rounded up. The status word read 3220h where the oracle had 3020h.
2. **FPREM/FPREM1 with a NaN operand.** C3, C2 and C0 were overwritten with the ALU's quotient bits; the 80387 leaves them unchanged and clears C1. In the observed case both operands were the QNaN indefinite.

3. **Reserved control-word bits were stored as loaded.** The 80387 forces bit 6 to one and bits 15–13 to zero for FLDCW, FLDENV and FRSTOR. Lua's DJGPP runtime loads 033Fh, which reads back as 037Fh on the host x87 and in Bochs.

## Why verification missed it

The 80387 host differential bench (`design/intel_80387/intel_80387dx/tb/tb_80387.cpp`) never loads a control word with bit 6 clear (its stub loads well-formed rounding/precision words). It also runs every case from `FNINIT`, so C1 and C0–C3 are always zero before the instruction under test. A failure to clear a bit, or to keep it, is invisible from that starting state. The bench therefore tested each instruction's outputs but never its effect on bits it does not compute.

## Fix and re-verification

- **C1 rule.** The VARIANT 2 controller clears C1 at the start of every numeric instruction, except the control forms listed above. The table was measured on the host x87 with C1 = 1 preset by a rounding divide.
- **FPREM/FPREM1.** With an invalid operation or a NaN operand they keep C3, C2 and C0 and clear C1 (also host-measured).
- **Control-word loads.** FLDCW, FLDENV and FRSTOR store `(v & 1F3Fh) | 0040h` (host-measured for 033Fh, 0000h, FFFFh, 1C3Fh and 0340h).
- **Regressions:**
  - 80387 host differential: 920,028/920,028 match; transcendentals within 4 ULP.
  - 8087: 246,729 checks pass.
  - 80287: 246,934 checks pass.
  - The 8087 and 80287 behaviour is unchanged (the fix is VARIANT 2 only).
- **Lockstep:** `FPUTEST.COM` runs with 0 mismatches; the full `fpu` scenario results are in the 80386 report.

## Prevention

- A differential bench must also start from non-reset states. Here that means presetting the condition codes and the other status bits before the instruction under test. The software lockstep does this naturally; it is now part of the 80386 software gate.
- For every state bit an instruction does not compute, the spec must say "kept" or "cleared", and a test must check it.
