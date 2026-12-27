# Test plan: Intel 80386 core

| Check | Command | Oracle / reference | Status |
| --- | --- | --- | --- |
| Lint | `scripts/run_lint.sh` | `verilator --lint-only -Wall` | pass |
| Physical-capture replay | `scripts/run_vectors.sh` | SingleStepTests/80386 `459d49fb` `v1_ex_real_mode`, captured on an 80386EX | 1,758,690 pass, 0 fail; 9 waived, 0 open |
| Formal | `scripts/run_formal.sh` | Division identity; ALU flags against integer definitions | pass |
| Synthesis | `scripts/run_synth.sh` | Yosys generic synthesis (`-noshare`) | pass (138,916 cells for core; see report) |
| Directed review regression | `scripts/run_review.sh` | Pin-level DX and SX tests (task IRET/NMI, BS16#, TF/REP, LOCK#/HOLD, shutdown/NMI, BUSY#, TR6/TR7, CR0.ET, TSS-in-LDT, 286 TSS EFLAGS) | pass |
| Original software (lockstep) | `scripts/run_software.sh` | Bochs 2.8 at cpu-level 3 with the rtltrace instrumentation (`sw/bochs`), running the Bochs legacy BIOS, FreeDOS 1.3, HIMEMX, JEMM386, CWSDPMI and NASM | see report |

## Replay method

For each record, the bench:

1. loads the 20-register initial state through the load port, seeds memory, and runs to HLT;
2. compares all registers. EFLAGS is compared through the capture's per-opcode `f_umask` (undefined flags are masked);
3. compares every captured final memory byte, and rejects any other write that changed memory. Pushed FLAGS images in exception frames are masked the same way as EFLAGS.

One upstream-revoked record is skipped. Nine records are waived with a reason pinned by hash (`scripts/sst386_waivers.json`).

## Code coverage

`scripts/run_coverage.sh` measures line, branch and toggle coverage of the capture replay, and line and branch coverage of all 17 lockstep scenarios, each capped at 2M instructions. On 2026-12-02 the merged totals were 59.3% of lines, 56.8% of branches and 57.6% of toggles. The breakdown is in the report.

## Coverage gaps in the oracle

- No captures exist for D8–DF, 0F00, 0F01, 0F02/03, 0F07 or 0F20–26. These paths are exercised only by construction or against the emulator oracle and are listed in the report.
- The captures never exercise TF/IF-driven events or reset.
- The 386EX is not a 386DX. Its bus cycles, SMM-lengthened timings and internal I/O registers are not DX evidence.

## Lockstep method (original software)

Bochs runs the software and streams, for every instruction, the architectural state before it, the memory bytes the CPU fetched or read that the bench does not yet hold, every memory write, every I/O cycle and every external interrupt (`sw/bochs/rtltrace.patch`). The RTL executes from the bench's memory image. At each instruction boundary the bench compares:

- all 54 state fields, including the segment descriptor caches, GDTR/IDTR/LDTR/TR and the control and debug registers;
- the bytes written, compared by effect;
- the I/O cycles.

Undefined flags are masked per opcode. A mismatch is reported and the trace state is reloaded, so each run lists every discrepancy class. The bench injects INTR at the instruction (or REP iteration) where Bochs took it and answers the RTL's INTA cycle with the traced vector.

The DX and SX variants put the bus unit in the loop. Memory and I/O respond at the pins with 0–2 wait states; on the DX, BS16# is asserted for I/O and the A0000h–FFFFFh window, modeling a 16-bit device on D15–D0 (both reads and writes).

Classes that are counted but not failed:

- **ESC/WAIT steps (when running without `--fpu`).** Without an attached 80387 (`cp_present_i = 0`), ESC/WAIT steps are resynchronised against Bochs.
- **Accessed/dirty-only differences.** Write differences confined to bits 5–6 of page-table doublewords depend on TLB contents and on when Bochs prefetches.

## Protection cases

`../../i486_reference/scripts/run_privilege.sh i386` runs the shared
[protection cases](../../../i486_reference/tb/privilege/README.md). They check ring,
IOPL, segment, page, gate, task-switch, V86 and debug rules against Intel's
manuals, and are independent of the Bochs lockstep runs.

## Bus arbitration

`../../i486_reference/scripts/run_arbitration.sh 386dx 386sx dlc slc` runs each CPU against a second bus master and checks
locked operations, coherency and the update of Accessed, Dirty and Busy bits. See the
[arbitration cases](../../../i486_reference/tb/arbitration/README.md).
