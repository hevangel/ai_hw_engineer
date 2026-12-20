# 2026-11-29 — 80386 core: MOV to/from CRn and DRn had direction and register file swapped

**Design:** `design/intel_80386/intel_80386dx` (`intel_80386_core`, shared with the 386SX).
**Found by:** the Bochs lockstep trace bench (`tb/tb_trace.cpp`) running FreeDOS + HIMEMX + JEMM386. At step 19,893,714 JEMM386 executes `0F 22 C0` (`MOV CR0, EAX`) to enter protected mode.

## What broke

The M1 handler for opcodes 0F 20–23 decoded opcode bit 0 as the direction and bit 1 as the debug-register select. The encoding is the other way round (230985-001, MOV CRn/DRn pages):

- 0F 20 is MOV r32, CRn and 0F 22 is MOV CRn, r32, so bit 1 is the direction;
- 0F 21/0F 23 are the DRn forms, so bit 0 selects the debug registers.

As a result:

- `MOV CR0, EAX` read a "debug register" (default case, zero) into EAX instead of writing CR0;
- `MOV EAX, CR0` read the wrong register file;
- every write to CR0/CR3, and therefore every protected-mode entry and paging enable done with MOV, was lost.

## Why verification missed it

- **No physical evidence.** The SingleStepTests 386EX real-mode set has no records for 0F 20–23. The M1 report listed MOV CR/DR as an "unvalidated path".
- **No directed test.** No bench test used these opcodes, and the M1 software gate (original software) was still open.
- **Self-consistent reading.** The decode comment and the case labels used the same wrong bit assignment, so nothing in the RTL looked contradictory.

## Fix and re-verification

- The handler now uses `opx[1]` for the direction and `opx[0]` for the DR select. DR0–DR3 are readable and writable, and writes to CR0/CR3 flush the TLB.
- **JEMM386 lockstep** (protected mode, paging, V86): from just before the mode switch to shutdown, 14,240,087 instructions. 1 mismatch remains (an interrupted ring-0 REP MOVSD, under investigation); it is not related to this fix.
- **SingleStepTests regression:** unchanged. The gate passes with the 20 listed open records.

## Prevention

- Every opcode the physical captures do not cover must be exercised by original software under the trace bench before a milestone closes. The bench now runs the BIOS, DOS boot, HIMEMX, JEMM386 and CWSDPMI programs.
- An "unvalidated path" listed in a report is an open defect risk, not a deferral. Each one gets a named test before its milestone is closed.
