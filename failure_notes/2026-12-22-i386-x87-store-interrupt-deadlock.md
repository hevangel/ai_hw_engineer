# 2026-12-22 - Shared 386/486 core: an interrupt during an x87 store hung the processor

## What broke

`design/intel_80386/intel_80386dx/src/intel_80386_core.sv`, used by the 386 DX
and SX, the i486 reference and the Am5x86.

Shareware Quake 1.06 on the Am5x86 stopped during start-up at linear address
`10033814h`, `FSTP qword [ESP]` after an `FDIVP`. The timer interrupt was still
served, but the program made no progress for more than 900 million CLK. The
same disk runs in QEMU.

## Root cause

An x87 store has three steps: the core writes the opcode to the coprocessor,
waits for PEREQ, and reads the operand. While it waited for PEREQ the core
accepted interrupts and returned to the start of the instruction. By then the
x87 unit had executed the store and popped its stack. It keeps BUSY# low until
its operand has been read. After the interrupt the core therefore waited at
the start of `FSTP` for BUSY# to go high, and the x87 unit waited for the core.

The window is only the few core clocks between the opcode and PEREQ, so an
interrupt has to arrive exactly there. Doom does not use the x87 and did not
hit it.

## Why the checks missed it

- The behaviour was written down: assumption A23 said that waits on BUSY# and
  on PEREQ are both interruptible. It has a basis for BUSY#, before the opcode
  is accepted (WAIT semantics, PC/AT IRQ 13). It was extended to PEREQ without
  a source.
- The A23 check in `tb/tb_review.cpp` covered only BUSY#.
- The lockstep suites compare instructions, with interrupts taken where the
  oracle took them, so none arrived inside an ESC instruction.
- Linux 1.2.13 boots with interrupts but uses the x87 only briefly.

## Fix

The core no longer accepts interrupts between writing the opcode and the last
operand transfer. A23 is corrected in the 386 DX specification.

## Prevention

- `design/amd_am5x86/amd_am5x86/tb/directed.s` runs x87 loads and stores while
  the bench raises INTR at random points. The old RTL hangs in this test at an
  `FSTP`; the fixed RTL passes.
- `design/amd_am5x86/amd_am5x86/scripts/run_games.sh` runs Doom and Quake and
  compares their frames with QEMU.
- Rule: if an instruction can be abandoned and restarted, name the last point
  at which nothing outside the core has changed, and test an event after it.
