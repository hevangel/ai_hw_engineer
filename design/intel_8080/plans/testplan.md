# Intel 8080 test plan

- Use the pinned external Intel emulator unchanged, without AMD flag patches.
- Exhaust all 16 ALU operations, operands and 32 flag combinations; compare
  A and the complete normalized PSW, including ANA/ANI and DAA.
- Sweep all 244 documented opcodes across 32 initial flag combinations.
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
  be identical, the console must contain `CPU IS 8080/8085` and `CPU TESTS OK`,
  and a bounded run catches hangs. `scripts/run_negative_software.sh` proves
  the gate rejects an RTL copy with inverted parity.
- Run 8080EXM.COM (2.9e9 instructions) with `sh scripts/run_exerciser.sh`, an
  optional long target (also run by `run_all.sh` when `I8080_LONG=1`): 25
  `PASS!` lines, no `ERROR`, identical console and checkpoints. Runtimes:
  CPUTEST 33,971,321 retirements, oracle 1 s, RTL about 23 s (~1.5M
  instructions/s); 8080EXM needs about 2.9e9 retirements, so roughly 30 min
  for RTL at that rate (RUN_TIMEOUT default 14400 s). Nightly policy: run
  `I8080_LONG=1 sh scripts/run_all.sh` or `sh scripts/run_exerciser.sh`; the
  per-commit gate is `run_software.sh` without 8080EXM.
- UVM checks READY stability, HOLD arbitration, EI delay, RST injection,
  HALT exit, reset retention, PSW/register preservation, I/O and validity
  faults. CALL stream tests exercise the provisional contract, not its
  Intel historical sign-off. Register-save ISR code is inherited from the
  AMD handbook and is identified as such, not relabeled Intel historical code.
- Add four bit-3 combinations for both register ANA and immediate ANI;
  expected flags are pinned to Intel's manual, including AC=0 and AC=1 cases.
- Watchdogs, expected case counts, opcode coverage and required success
  messages reject incomplete runs.
