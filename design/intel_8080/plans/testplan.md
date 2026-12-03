# Intel 8080 test plan

- Use the pinned external Intel emulator unchanged, without AMD flag patches.
- Exhaust all 16 ALU operations, operands and 32 flag combinations; compare
  A and the complete normalized PSW, including ANA/ANI and DAA.
- Sweep all 256 opcodes (244 documented plus 12 aliases) across 32 initial
  flag combinations (8,192 cases, 81,888 checks).
- `tb_bus_order` (35 tests, oracle-blind where the oracle differs): aliases,
  XTHL write order H then L, injected XTHL, HALT 8Ah/2Bh, injected operand
  status 03h (INTA, systems manual p. 5-8), EI/DI, reset retention. `run_negative.sh` must show the old RTL
  (`b508385`) failing it.
- `run_native.sh`: regenerate `i8080_timing.csv` and diff, then measure all
  256 opcodes x 3 READY modes, HOLD at every offset, HALT/INT wake, EI delay,
  RESET on `intel_8080_native`, with two negative controls. Directed tests
  also cover an interrupt-supplied CALL (statuses 23h, 03h, 03h, three INTA
  strobes from the 8228-style fixture, no MEMR, READY modes 0-2 and the DD
  alias) and one-clock INT pulses at 64 running and 40 halted offsets. Every
  native run (`tb_native` and `tb_software -DNATIVE`) checks the sequencer's
  T1 prediction against the core's next request (`tb/native_predict_check.svh`).
  `run_native_software.sh` repeats the unit bundle, TST8080, 8080PRE and
  CPUTEST through the native pins. `run_mutation.sh` requires 16 mutants killed.
- Sweep (original item, now 256 opcodes as above) all documented opcodes.
  Check exact post-instruction PC, next fetched/executed opcode, registers,
  stack pointer, flags and memory/I/O effects. Poison unused memory with HLT.
- Run original hash-verified TST8080.COM and 8080PRE.COM; compare retirement
  traces and complete BDOS output. BDOS service is provided outside program
  bytes by the harness. Include this regression in `run_all.sh`.
- Run original hash-verified CPUTEST.COM (SuperSoft Diagnostics II, about
  3.4e7 instructions) in `run_software.sh` using the console-only mode of
  `scripts/run_console.sh`: oracle and RTL run to the CP/M warm-boot exit
  without a per-instruction trace; console bytes, retirement counts and
  rolling FNV-1a architectural-state checkpoints (every 2^20 retirements) must
  be identical, and `scripts/check_console.sh cputest` must accept the
  transcript: none of the program's own failure messages (`CPU FAILED:`,
  `ERROR COUNT`, ` ERRORS`, `CHECKSUM ERROR--`, `BUFFER MATH ERROR`), the exact
  line `CPU IS 8080/8085`, `CPU TESTS OK` as the last line, and the pinned
  transcript SHA-256. A bounded run catches hangs. `scripts/run_negative_software.sh` proves
  the gate rejects an RTL copy with inverted parity.
- Run 8080EXM.COM (2.9e9 instructions) with `sh scripts/run_exerciser.sh`, an
  optional long target (also run by `run_all.sh` when `I8080_LONG=1`):
  `scripts/check_console.sh exm` requires the 25 group names stored in
  8080EXM.COM, each exactly once and in order with `PASS! crc is:`, no
  `ERROR ****`, and `Tests complete`; console and checkpoints must be identical.
  The checker was exercised on synthetic transcripts (good, duplicated group,
  truncated, CRC error, swapped order, missing `Tests complete`). The full
  functional follow-up run passed all 25 groups and matched the oracle for
  2,919,050,698 retirements, 2,784 checkpoints and the full transcript.
  The run took 38 s in the oracle and 2,585 s in RTL
  (`RUN_TIMEOUT` defaults to 14,400 s per simulator). For nightly runs use
  `I8080_LONG=1 sh scripts/run_all.sh` or `sh scripts/run_exerciser.sh`; the
  per-commit gate is `run_software.sh` without 8080EXM.
- With INT pending, check that `EI; EI; NOP` emits normal opcode fetches
  for the second EI and the NOP before acknowledging RST 7. Require INTA at
  the address immediately after the NOP and the next opcode fetch at 0038h
  after the stack writes. The native BMC prediction assertion checks status
  agreement across T1 and T2 for all reachable sequences within its bound.
- UVM checks READY stability, HOLD arbitration, EI delay, RST injection,
  HALT exit, reset retention, PSW/register preservation, I/O and validity
  faults. CALL stream tests expect status 03h for interrupt-supplied operand
  bytes; this is not an Intel historical-system sign-off. Register-save ISR code is inherited from the
  AMD handbook and is identified as such, not relabeled Intel historical code.
- Add four bit-3 combinations for both register ANA and immediate ANI;
  expected flags are pinned to Intel's manual, including AC=0 and AC=1 cases.
- Watchdogs, expected case counts, opcode coverage and required success
  messages reject incomplete runs.
