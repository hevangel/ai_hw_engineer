# AMD K5: a user program could stop the processor; x87 exceptions were tested only when masked

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-24.

By the protection cases of issue #602 (`design/i486_reference/tb/privilege`):

1. A program at CPL 3 that entered a supervisor page whose line was still in a
   prefetch buffer got no page fault. The processor waited forever.
2. IRETD to virtual-8086 mode cut EIP to 16 bits. An EIP above FFFFh must raise
   #GP(0) before the mode changes.

By x87 programs with unmasked exceptions, compared with the host processor:

3. FPTAN and FSINCOS with the precision exception unmasked waited forever for
   IGNNE# when CR0.NE was 0. With CR0.NE = 1 the #MF was reported at the
   instruction itself instead of the next waiting one.
4. When the next waiting instruction was ready to retire in the same clock as the
   one that raised an exception, it ran, and a later instruction took the #MF.
5. An unmasked invalid, zero-divide or denormal exception prevents the operation,
   but PE, C1 and, for FPREM, the condition codes still changed. FLD of a single
   or double denormal did not push its value. FXTRACT with a full stack wrote
   ST0. FSCALE wrapped around when even the adjusted exponent was out of range.

By writing down the inherited x86 rules in the specification, each with its source
and its test:

6. FERR# stayed high while IGNNE# was low. AMD's manual (18524C p. 5-63) says that
   IGNNE# does not affect it.

## Root cause

1. `src/k5_fetch.sv` looked lines up in two places. The one that delivers bytes
   checked the U/S bit, the one that requests lines did not and saw nothing to do.
2. `iretv` in `ucode/20_sys.uc` masked EIP where it had to check it.
3. and 4. `src/k5_rob.sv` checked for a pending exception at each ROP, with the
   flags of the clock before. Instructions of two x87 results met their own
   exception, and an instruction in the same clock met none.
5. `src/k5_fpu.sv` cancelled the result but not the flags.
6. FERR# was tied to waiting or to #MF, not to meeting the exception.

The manuals state nearly all of these rules. The K5 specification did not: it covered
what is new in the K5 and took the ordinary x86 rules as known.

## Why verification did not catch it

- The test of a user fetch from a supervisor page used a page that was in neither
  prefetch buffer.
- Every random x87 program kept all exceptions masked. The report gave the number
  of programs, not this restriction.
- The few directed #MF tests used a zero divide, which cancels the instruction
  and restarts the pipeline, and so hides the same-clock case.

## Fix and re-verification

The lookup checks U/S in both places, IRETD checks the limit, and the check for a
pending exception is made once per instruction and includes the flags of the same
clock. On the old RTL `k5fault` fails and then hangs. The protection cases agree
except where AMD's manual or the K5 specification differs; `run_cases.py` lists
those three with their sources.

## Prevention

- The specification has a section *Inherited x86 rules*: paging, changes of mode and
  x87 errors, with source and test for each. Rules without a test are marked.
- `run_sim.sh` runs the protection cases, also with random bus timing, and 800
  short x87 programs in which a third of the instructions run with random masks.
- `k5fault` checks the exact address of #MF after five instructions and three
  kinds of waiting instruction.
- Rule: when a random test fixes a control register, its report says so.
