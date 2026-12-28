# Pentium FPU: instruction pointer of FNOP and FNSTSW AX

**Design:** `design/intel_pentium/p5` (`src/p5_fpu.sv`)
**Found by:** a small program on an Intel processor, while the FPU pipeline was designed

## What broke

FNSTENV and FNSAVE store the address of the last x87 instruction (FIP). After
FNOP the core still gave the instruction before it, and after FNSTSW AX it gave
the FNSTSW. The processor does the opposite in both cases.

## Root cause

The default case of the decoder treated FNOP as a control instruction and
FNSTSW AX as an ordinary one. This is what Unicorn (QEMU 5.0) does, and the
x87 fixtures compare the saved environment with Unicorn, so they confirmed the
error. The vectors recorded from an Intel processor (`tb/test_fpu_hw.py`) hold
results, tags and status but not FIP. The manual does say of FNOP that it
"affects nothing except instruction pointers" (241430-004, FNOP).

## Fix

FNOP updates FIP and the opcode, FNSTSW AX does not. With `FP_REF = 1`, which
exists to match Unicorn, the old behavior stays.

## Verification

`tb/test_core_system.py fpu` checks FIP after FNOP, FXCH alone and paired, FADD,
FNSTSW AX, FLDCW and FNCLEX.

## Prevention

A reference mode that reproduces an emulator hides the emulator's errors. For
each difference allowed under `FP_REF`, a directed check must cover the real
mode with a value from the manual or from hardware.
