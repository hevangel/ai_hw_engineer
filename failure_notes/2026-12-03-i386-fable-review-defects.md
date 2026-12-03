# 2026-12-03 — Intel 80386: task-return #TS, BS16# read lanes, NMI unmask, TF/REP and LOCK# found by external review

## What broke

An external code review of `design/intel_80386/` (Fable review against commit `b851715e`, audited against `fccde29`) found defects on paths neither the physical 386EX real-mode captures nor the FreeDOS/JEMM386/CWSDPMI Bochs lockstep runs exercised:

1. **IRET with NT = 1 always raised #TS (HIGH):** `src/intel_80386_core_pm.svh:614-616` checked `dhi[10:8] != 3'b001` (which requires the TSS busy bit `dhi[9]` to be 0) and simultaneously required `dhi[9]` to be 1 when `t_kind == 2'd2` (IRET). No descriptor can satisfy both, so every task return through the back link faulted with `#TS`.
2. **BS16# upper-half read lanes (HIGH):** `src/intel_80386dx_bus.sv` read upper-half BS16# bytes from `d_i[31:16]` instead of `d_i[15:0]` (HRM 3.1.9). Commit `fccde29` fixed upper-half write duplication (`wdup`), but both the bus unit and `tb/tb_trace.cpp` (plus `formal/intel_80386dx_bus_props.sv`) still routed BS16# reads on `D31-D16`.
3. **NMI remained masked after IRET task return (MEDIUM):** `S_TASK` never cleared `nmi_block` on `t_kind == 2'd2` (PRM 9.2.1), blocking all subsequent NMIs.
4. **TF did not trap between REP string iterations (MEDIUM):** `src/intel_80386_core.sv` exited the repeat loop for interrupts, `rep_stop_i` and `db_hit`, but not `db_bs`.
5. **LOCK# asserted only for INTA (MEDIUM):** Neither bus unit held `LOCK#` across `LOCK`-prefixed RMW instructions, `XCHG mem`, descriptor updates, or page-table updates, nor refused `HOLD` while locked (HRM 3.5.1).
6. **Additional LOW items:** `S_SHUTDOWN` did not wake on unmasked NMI (HRM 3.1.8); `WAIT`/`ESC` waits on `BUSY#`/`PEREQ` were not interruptible; `MOV` to/from `TR6`/`TR7` (`0F 24`/`0F 26`) raised `#UD`; direct TSS selectors with `TI = 1` (LDT) were accepted instead of `#GP(sel)` (PRM 7.3); 286 TSS loads preserved outgoing `EFLAGS[31:16]` instead of zero-extending; reset `CR0.ET` was hardcoded to 0 instead of sampling `cp_present_i` (PRM 10.1).

## Root cause

- **Unexercised protected-mode and pin paths:** CWSDPMI switches tasks with `JMP` only; no traced program took an NMI through a task gate, single-stepped a `REP` string instruction, asserted `HOLD` during a locked RMW, or woke from shutdown with NMI.
- **Shared RTL/bench assumption on BS16# reads:** `tb/tb_trace.cpp` and `formal/intel_80386dx_bus_props.sv` drove BS16# read data on `D31-D16` for upper-half cycles, matching the RTL's own bug, so millions of BS16# lockstep cycles passed without detecting it.

## Fix and re-verification

- Fixed `intel_80386_core_pm.svh` (task-return busy-bit check, `nmi_block` clear on IRET task switch, LDT TSS `#GP`, 286 TSS `EFLAGS[31:16]` zero-extension).
- Fixed `intel_80386dx_bus.sv`, `tb/tb_trace.cpp`, and `formal/intel_80386dx_bus_props.sv` to route upper-half BS16# reads on `D15-D0` with `D31-D16` poisoned to `0xFFFF` in the bench.
- Added `lock_o` from `intel_80386_core` through `intel_80386_pfq` to `intel_80386dx_bus` and `intel_80386sx_bus`, holding `lock_n` low across locked RMW/XCHG/descriptor/page-table cycles and refusing `HOLD` while low.
- Fixed `intel_80386_core.sv` for `TF` between `REP` iterations (without setting `RF` for `db_bs` alone), `S_SHUTDOWN` NMI wake-up, interruptible `WAIT`/`ESC` waits on `BUSY#`/`PEREQ`, `MOV TR6/TR7`, and reset `CR0.ET = cp_present_i`.
- Added directed pin-level regression `tb/tb_review.cpp` (`scripts/run_review.sh`, wired into `scripts/run_all.sh`) covering both `intel_80386dx` and `intel_80386sx`. Re-ran lint (`verilator -Wall`), `run_loadall.sh`, `run_review.sh`, and Yosys synthesis.

## Prevention

- Model external bus devices in testbenches strictly from the hardware manual's pin rules (e.g., a 16-bit BS16# device drives only `D15-D0` and poisons `D31-D16`) rather than mirroring the bus unit's lane indexing.
- Include directed pin-level tests in `scripts/run_all.sh` for task-switch returns (`IRET` with `NT = 1`), NMI re-delivery, `LOCK#` + `HOLD` arbitration, shutdown NMI wake-up, and `TF` over `REP` strings whenever software oracles do not reach them.
