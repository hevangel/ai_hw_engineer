# Am9080A verification report

Verified December 3, 2026 in `hevangel/ai-hw-engineer:latest`, using Verilator
5.054, Yosys 0.71, SymbiYosys/ABC/Z3 and xezim with UVM 1800.2-2017.
Reproduce the complete observed flow:

```sh
sh design/amd_am9080/scripts/run_all.sh
```

## Observed results

- RTL `verilator --lint-only -Wall`, timed differential testbench lint and
  directed bus-order testbench lint: pass without warnings. No blanket
  lint-warning suppression.
- ALU: 16,842,752 exhaustive comparisons against the immutable external
  emulator, covering all operands and all 32 status combinations for eight
  binary operations, plus every value/status combination for INR, DCR, DAA,
  rotations and CMA. Only the independently sourced AMD ANA correction is
  applied to the Intel oracle. Zero failures.
- Instruction regression: all 244 documented opcodes over all 32 flag
  combinations, 7,808 cases and 78,048 exact retirement/next-instruction/effect
  checks. Includes SP wrap, direct-word wrap, both branch conditions, PSW,
  actual next fetched/executed instructions, and memory/I/O effects.
  Unused memory is HLT poison; no padding absorbs an incorrect PC. Every
  expected state is produced by the external artifact, not an RTL-derived ISS.
- Directed oracle-independent bus-order regression (`tb/tb_bus_order.sv`,
  `scripts/run_bus.sh`): 30 tests, 0 failed, 0 errors. Verifies XTHL write
  order (H to SP+1 in M4 before L to SP in M5, per AMD handbook 3-62, including
  SP=FFFF wrap and READY/HOLD stalls), HALT acknowledge status `8Ah` while
  halted and under HOLD, wake with `2Bh` on INT, AMD Null cycle `02h` for
  injected multi-byte operands (handbook Table 2-1 p. 2-4, p. 2-7, Fig 2-18),
  EI/DI boundaries, and sticky `fault_o` on all 12 undocumented opcodes
  (handbook 3-2) and injected XTHL (handbook 2-12, 2-14).
- Negative control (`scripts/run_negative.sh`): replays pre-fix RTL
  (`b851715`) against `tb_bus_order.sv` and confirms both escaped defect
  classes fail (`BUS ORDER FAILED: 30 tests, 8 failed, 14 errors`, detecting
  `XTHL SP=8000`, `XTHL SP=FFFF wrap`, `HLT status 8Ah`, and `EI;HLT wakes`).
- Unmodified historical software (`scripts/run_software.sh`):
  - `TST8080.COM` (Microcosm Associates, 1980) passes with 661 retirement
    checks including ten explicit bootstrap instructions.
  - `8080PRE.COM` passes with 1,071 retirement checks including the same
    bootstrap.
  - `CPUTEST.COM` (SuperSoft Diagnostics II, 1981) runs via console-only
    checkpoint differential (`scripts/run_console.sh`): 33,814,738 retirements,
    console output and all 33 rolling FNV-1a checkpoints identical to the
    AMD-adapted oracle. Its sole divergence from Intel 8080 is test `01A7H`
    (`A0h` = `ANA B`, `ERROR COUNT 0001H`), directly confirming AMD's
    intentional `AC=0` on `ANA`/`ANI`.
  - Parity-inverted ALU negative control (`scripts/run_negative_software.sh`)
    passes: the CPUTEST console/checkpoint gate rejects the mutated RTL.
  - Optional `8080EXM.COM` differential harness is provided in
    `scripts/run_exerciser.sh` (`AM9080_LONG=1`); not run in the default
    `run_all.sh` gate.
  Original program bytes and SHA-256 hashes are verified.
- UVM: 16 control/fault scenarios, 114 independent control snapshots, 387 clock
  steps and 145 acknowledged transfers, zero UVM_ERROR/UVM_FATAL. Covers
  READY wait, HOLD, HALT (`8Ah` status checked in scoreboard), interrupt,
  memory-fetched XTHL write order (H to SP+1 then L to SP), invalid opcodes,
  injected XTHL fault and I/O.
- Manufacturer historical code: the UVM CALL ISR executes the actual
  PUSH PSW/B/D/H, POP H/D/B/PSW, EI/RET skeleton from handbook 15-2 / PDF
  301, including Figure 15-3. A pending INT during EI must not preempt RET;
  the return PC and all saved registers/status are checked exactly.
- Formal: all six tasks pass. ALU depth-2 BMC, unbounded induction and 18
  reachable covers prove the independently derived arithmetic/flag equations.
  CPU depth-32 ABC BMC, unbounded SMT induction and 11 reachable covers
  prove controller reset/retention, stall stability, HOLD/fault bus suppression,
  retirement, logical status-space properties (including AMD Null `02h`),
  XTHL M4/M5 write order (`X_WHI` to SP+1 before `X_WLO` to SP) and HALT
  `8Ah` status. This is not a formal proof of every complete instruction;
  instruction semantics use the independent differential and historical-software
  regressions above.
- Synthesis: 4,038 cells including 389 in the combinational ALU (Yosys 0.71);
  no latches, no warnings/errors, and Yosys `check -assert` passes.

## Verification findings and boundaries

A December 3, 2026 review comparing `amd_am9080.sv` against Intel 8080 PR #355
(`b851715`) and the 1977 AMD handbook caught two escaped defects — reversed
XTHL write order (L before H instead of handbook 3-62's H to SP+1 then L to SP)
and missing `8Ah` Halt Acknowledge status while halted (Table 2-1 p. 2-4, p. 2-7).
Both were fixed and documented in
`failure_notes/2026-12-03-am9080-xthl-write-order-and-halt-status.md`, with
directed and negative-control regressions now wired into `run_all.sh`.

The other three differences from Intel 8080 PR #355 were intentionally NOT
ported to Am9080A after checking the 1977 AMD handbook:
- Injected multi-byte operand cycles remain `02h` (AMD's documented Null cycle,
  Table 2-1 p. 2-4, p. 2-7, Fig 2-18 p. 2-14, with `MEMR=0`), not Intel's `82h`.
- Injected XTHL remains a sticky `fault_o` validity boundary per AMD handbook
  pp. 2-12 and 2-14, which explicitly exclude XTHL as an interrupt response.
- The 12 undocumented opcodes (`08,10,18,20,28,30,38,CB,D9,DD,ED,FD`) remain a
  sticky `fault_o` validity boundary per handbook p. 3-2 because no AMD source
  or physical Am9080A test proves undocumented-alias execution on AMD's mask.

The supplied xezim/UVM runtime emits 23 `UVM/COMP/NAME` warnings for valid
ordinary component/library names (including `driver`, `scoreboard` and UVM
FIFO ports). They remain visible in the log; they are not suppressed or
reported as zero warnings. Functional UVM checks and covers complete with
zero errors/fatals. Standalone RTL/testbench Verilator lint is clean.

The core is a complete documented-instruction **functional reconstruction**
of Am9080A. Its ready/valid bus is not the original two-phase pin waveform,
and its implementation-step counts are not manufacturer T-state timings.
The unsuffixed earlier revision, electrical characteristics and unspecified
opcodes are not assigned invented guarantees. See the specification for the
reset adapter and explicit validity-fault boundary.
