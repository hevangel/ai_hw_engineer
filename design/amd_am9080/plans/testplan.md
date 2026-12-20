# Test plan

- Immutable external C oracle, with only the manufacturer-specified AMD
  ANA/ANI AC adaptation in a separately documented wrapper.
- Exhaustive ALU values/flags including subtract auxiliary carry, DAA and all
  rotation cases; cover AMD ANA distinction explicitly.
- All 244 documented opcodes, every condition outcome, register/memory
  destination, stack wrap, direct-address wrap, PSW and next-PC checks.
- Instruction tests verify the exact next opcode actually fetched; no padding
  is allowed to absorb an incorrect PC.
- Original TST8080.COM (Microcosm Associates, 1980), 8080PRE.COM and additional
  historical code as appropriate; no patched instruction bytes. BDOS is a
  documented harness service. Compare complete retirement state and bus writes.
- Manufacturer handbook 15-2 ISR skeleton (PUSH PSW/B/D/H, POP H/D/B/PSW,
  EI/RET): execute the actual instruction sequence with a pending interrupt
  during EI to validate delayed recognition and restored return context.
- UVM sequences drive transaction responses, READY stalls, HOLD, external
  interrupt byte streams, HALT exit, EI/DI boundaries and reset retention.
- All unused opcodes and injected-XTHL fault contract; no alias guarantees.
- Directed oracle-independent bus-order testbench (`tb/tb_bus_order.sv`,
  `scripts/run_bus.sh`) checks XTHL M4/M5 write order (H to SP+1 then L to SP,
  including SP=FFFF wrap and READY/HOLD stalls), HALT `8Ah` status and `2Bh`
  wake, AMD Null `02h` injected-operand cycles, EI/DI boundaries, and sticky
  `fault_o` on the 12 undocumented opcodes and injected XTHL.
- Negative controls: `scripts/run_negative.sh` confirms the pre-fix RTL
  (`b851715`) fails the XTHL and HALT `8Ah` bus-order checks;
  `scripts/run_negative_software.sh` confirms a parity-inverted ALU mutant
  fails the CPUTEST console/checkpoint gate.
- Console-only differential software harness (`scripts/run_console.sh`): runs
  CPUTEST.COM in `run_software.sh` and optional 8080EXM.COM via
  `scripts/run_exerciser.sh` (`AM9080_LONG=1`), comparing console bytes,
  retirement counts and rolling FNV-1a checkpoints every 2^20 retirements
  against `oracle_trace --console-only`.
- Watchdogs, exact case/opcode counts and pass markers reject incomplete runs.
