# Implementation plan: Intel 80386 core and DX/SX profiles

Canonical issue: https://github.com/hevangel/ai_engineer/issues/116 (DX #274, SX #275).

## Milestones

| Milestone | Scope | Exit evidence | Status |
| --- | --- | --- | --- |
| M1 | Real-address mode, complete real-mode general ISA with 16/32-bit operand and address sizes, precise faults, real-mode interrupt delivery | Every pinned real-mode capture file replays except the listed open discrepancies; lint, synthesis | Done except the listed open items |
| M1b | Original-software gate | The Bochs BIOS and a FreeDOS boot run in lockstep against an independent emulator trace | Done (see report) |
| M2 | Protected mode: descriptor loads and caches, privilege levels, call/interrupt/trap/task gates, TSS task switch (386 and 286 formats), #TS/#NP/#SS/#GP error codes, double fault, IOPL and I/O permission bitmap, 0F 00/LAR/LSL/ARPL | Lockstep runs of HIMEMX, JEMM386 and CWSDPMI (which uses task switches) | Done; open: SingleStepTests protected-mode sets when published, LOADALL |
| M3 | Paging: two-level page tables, TLB, CR2/CR3, page faults with error codes, accessed/dirty bits, 386 supervisor rules (no CR0.WP) | Lockstep runs of JEMM386 and CWSDPMI | Done; TLB organisation differs (A12) |
| M4 | Virtual-8086 mode, IOPL-sensitive instructions, V86 interrupt and IRET | Lockstep: DOS, MEM and DIR under JEMM386, DPMI programs under JEMM386 | Done |
| M5 | Debug registers DR0–DR7 breakpoints, single-step trap, RF | Directed tests from the PRM chapter 12 rules; DEBUG.COM under the trace bench | Planned (registers and RF stored; no breakpoint or TF trap) |
| M6 | 386DX native bus unit: 32-bit D bus, BE3#–BE0#, BS16# dynamic sizing, READY#, LOCK#, HOLD/HLDA, INTA and halt cycles | DOS boot through the pin-level bench with wait states and BS16# cycles | Done except NA# pipelining (B1) and the 80387 interface |
| M7 | 386SX native bus unit (see ../intel_80386sx/plans) | DOS and DPMI runs through the SX pin-level bench | Done except NA# (B1) |
| M8 | 80387 attached through the coprocessor protocol; ESC instructions executed instead of skipped by the trace bench | Lockstep with Bochs's FPU | Planned |

## M1 structure

- `src/intel_80386_pkg.sv`: ALU, shifter, double shifter, condition codes and flag helpers.
- `src/intel_80386_decode.sv`: combinational instruction-format decoder.
- `src/intel_80386_divider.sv`: iterative divider.
- `src/intel_80386_core.sv`: fetch, decode latch, micro-sequenced execution, segment checks, paging and TLB, the instruction boundary (interrupts).
- `src/intel_80386_core_pm.svh`: interrupt delivery, descriptor reads, segment loads, far transfers, I/O permission, task switch.
- `src/intel_80386dx_bus.sv`, `src/intel_80386sx_bus.sv`, `src/intel_80386dx.sv`, `../intel_80386sx/src/intel_80386sx.sv`: bus units and chip tops.
- `tb/tb_trace.cpp`, `scripts/run_lockstep.sh`, `scripts/run_software.sh`, `sw/`: the Bochs trace oracle and the original-software gate.
- `tb/tb_replay.cpp`: Verilator bench that replays the capture records.
- `scripts/`: capture reader, vector preparation, gate scripts.

## Engineering rules carried forward

- Every behaviour not stated by the PRM gets an `ASSUMPTION:` tag and a spec entry, and is checked against real captures or software before sign-off.
- Fixes for capture mismatches cite the capture file and record that pins the behaviour.
- The open-discrepancy list is exact: the gate fails both on a new failure and on a listed record that starts passing.
