# 2026-12-03 — Am9080A: reversed XTHL write order and missing HALT 8Ah status

## What broke and how it was observed

A source-diff review comparing `design/amd_am9080/src/amd_am9080.sv` against the
Intel 8080 fixes in PR #355 (commit `b851715`) identified five behavioral
differences. Checking each against AMD's primary authority — the *1977 AMD
8080A/9080A MOS Microprocessor Handbook* — confirmed two escaped defects in the
Am9080A controller:

1. **Reversed XTHL write order** (`amd_am9080.sv` states `X_WLO` -> `X_WHI`):
   the core wrote `L` to `SP` first and `H` to `SP+1` second. AMD handbook
   p. 3-62 (*XTHL Execution States*) specifies M2 read `SP`, M3 read `SP+1`,
   M4 write `H` to `SP+1`, then M5 write `L` to `SP`.
2. **Missing Halt Acknowledge status `8Ah`** (`amd_am9080.sv` default arm):
   while `halted_o` was asserted, `bus_status_o` drove `02h` instead of `8Ah`
   (`MEMR=1`, `HLTA=1`, `WO#=1`), contradicting AMD handbook Table 2-1 (p. 2-4),
   p. 2-7 (*Halt Acknowledge*), and Figure 2-15 (p. 2-12).

The other three differences from #355 were verified not to be Am9080A defects:
- Injected multi-byte operand status `02h` is AMD's documented *Null* machine
  cycle (Table 2-1 p. 2-4, p. 2-7, Fig 2-10, Fig 2-18 p. 2-14), which clears
  `MEMR` to inhibit main memory (unlike Intel's 8228 model driving `82h`).
- Injected `XTHL` raising sticky `fault_o` reflects AMD's explicit exclusion on
  pp. 2-12 and 2-14 ("any instruction except XTHL can be used").
- The 12 undocumented opcodes raising sticky `fault_o` remain an intentional
  model-validity boundary per handbook p. 3-2 because no AMD source or physical
  Am9080A test verifies alias execution on AMD's revised mask.

## Root cause (why verification did not catch it)

- **XTHL write order:** The differential software/unit harness
  (`tb/tb_software.sv`) intentionally accepted either write ordering for
  two-write instructions because the `superzazu/8080` C oracle writes the low
  byte first, producing the same final memory image. Neither `amd_am9080_props.sv`
  nor `amd_am9080_uvm_pkg.sv` asserted the handbook's M4/M5 write sequence.
- **HALT `8Ah` status:** Neither the formal properties (`amd_am9080_props.sv`)
  nor the UVM scoreboard (`amd_am9080_uvm_pkg.sv`) checked `bus_status_o` while
  `halted_o` was asserted; only interrupt-acknowledge cycles (`23h`/`2Bh`/`02h`)
  and I/O cycles (`42h`/`10h`) had status assertions.

## Fix and re-verification

- Reordered the XTHL write states in `design/amd_am9080/src/amd_am9080.sv` to
  `X_RHI -> X_WHI -> X_WLO` so M4 writes `H` to `SP+1` and M5 writes `L` to
  `SP`.
- Changed the idle/default `bus_status_o` assignment in `amd_am9080.sv` to
  `halted_o ? 8'h8a : 8'h02`.
- Added oracle-independent directed bus-order tests in
  `design/amd_am9080/tb/tb_bus_order.sv` (`scripts/run_bus.sh`), formal
  assertions and covers in `design/amd_am9080/formal/amd_am9080_props.sv`,
  UVM scoreboard/sequence checks in `design/amd_am9080/tb/amd_am9080_uvm_pkg.sv`,
  and a negative-control script (`scripts/run_negative.sh`) that replays the
  pre-fix RTL (`b851715`) against `tb_bus_order.sv` and confirms both defect
  classes (`XTHL SP=8000`, `XTHL SP=FFFF wrap`, `HLT status 8Ah`,
  `EI;HLT wakes`) fail on the old source and pass on the fixed source.
- Added CPUTEST.COM console/checkpoint differential verification and a
  parity-inverted ALU negative control (`scripts/run_negative_software.sh`).

## Prevention

- Whenever a differential testbench waives a bus-level property (such as
  two-write order) to accommodate an instruction-level oracle, pair that waiver
  with an oracle-independent bus-order testbench (`tb_bus_order.sv`) and formal
  assertions checked against the manufacturer's machine-cycle state table.
- Assert every row of the manufacturer's status-word table (including idle/HALT
  states, not just active bus requests) in both formal properties and UVM.
- Keep `scripts/run_negative.sh` wired into `scripts/run_all.sh` so regressions
  that weaken these directed checks are caught automatically.
