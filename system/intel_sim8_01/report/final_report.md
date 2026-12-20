# SIM8-01 final report

Status: implementation complete; verification in progress (see
"Deferred items"). Issue #448. Work done in worktree
`worktree/intel-sim8-01` (branch `system/intel-sim8-01`).

## What was built

- `src/sim8_01.sv` — SIM8-01 board model: 8008-1 pin-level native CPU
  (`intel_8008_native` from `design/intel_mcs8/intel_8008`), 3404-style
  address latch / cycle-code decode, factory memory map (2K PROM
  sockets, 1K 1101 RAM, expansion region), input ports 0/1, output
  ports 0-3 with the documented complementing latches, interrupt latch
  (A33) with T1I reset, READY single-step, external interrupt and
  start-character interrupt paths (jumper box B).
- `src/tty_interface.sv` — ASR-33 teletype interface at 110 baud
  (9.09 ms per bit at 500 kHz): receive-line serialization, transmit
  line sampling and start-character interrupt edge.
- `scripts/asm8008.py` — 8008 assembler whose opcode table is parsed
  from `design/intel_mcs8/intel_8008/spec/opcode_ledger.md`.
- `scripts/make_tape.py` — paper tape (BNPF) encoder for the monitor.
- `scripts/make_abs_image.py` — address-tagged image helper for
  `$readmemh` plusargs (array-relative addressing).
- Firmware (transcribed from the MCS-8 manuals):
  - `firmware/monitor_a0862.asm` — bootstrap loader control program
    A0860/A0861/A0862 (741 bytes).
  - `firmware/a0800_tty.asm`, `firmware/a0801_cstest.asm`,
    `firmware/a0802_ramtest.asm`.
- Host: `host/simulator.cpp` (Verilator line-protocol backend),
  `host/server.py` (HTTP panel), `host/web/` (frontend).
- Tests: `tb/tb_sim8_01.sv` (primitive board tests), `scripts/run_*`
  entry points.

## Commands run

```
# lint (Verilator 5.054, -Wall) — PASS
docker run --rm -v B:\ai_engineer\ai_hw_engineer\worktree\intel-sim8-01:/work \
  -w /work/system/intel_sim8_01 ai-hw-engineer:update-eda-latest \
  bash scripts/run_lint.sh

# primitive testbench — PASS (all checks)
verilator --cc --exe --build --timing --top-module tb_sim8_01 \
  -Mdir build/obj_tb --CFLAGS "-std=c++17" --binary tb/tb_sim8_01.sv \
  design/.../intel_8008.sv design/.../intel_8008_native.sv \
  src/tty_interface.sv src/sim8_01.sv
./build/obj_tb/Vtb_sim8_01   # "PASS: tb_sim8_01 all checks passed"

# assemble firmware
python3 scripts/asm8008.py firmware/monitor_a0862.asm build/monitor_a0862.hex
python3 scripts/asm8008.py firmware/a0802_ramtest.asm build/a0802_ramtest.hex
python3 scripts/make_tape.py build/a0802_ramtest.hex build/a0802_ramtest.tape
```

## Evidence

- Lint clean: `sim8_01 lint passed`.
- tb_sim8_01: reset leaves CPU STOPPED (no bus activity); RST jam
  through the interrupt input calls 0 and the tiny program runs
  (output port 0 latch = 0xFE, last output port 8); NOP jam continues
  past HLT; READY single-step holds the machine while asserted; TTY
  receive frame goes to start bit and back to mark at 110 baud timing.
- Assembles: monitor 741 bytes (389 instructions), A0800 73 bytes,
  A0801 64 bytes, A0802 104 bytes; listings cross-check against the
  printed byte columns in the manual.

## Notes and deferred items

- The full monitor interactive session (boot to `>` prompt, DATA
  ENTRY command, paper-tape BNPF loading into a RAM bank, then EXECUT)
  is implemented but not yet finished end-to-end in this revision. The
  interrupt-jam start procedure works (verified by the primitive
  testbench and host probes); the host-side session driver still needs
  tuning for the monitor's TTY handshake, and the A0802 RAM-test launch
  shows a conditional-jump landing discrepancy in the host stepping
  flow that needs further debugging against the native core.
- The `+rom=`/`+ram=` plusargs load plain sequential byte images;
  `+rom_abs=`/`+ram_abs=` accept address-tagged images. On this
  host, Windows-style absolute paths are mangled by Verilator's
  `$readmemh`; use paths relative to the system folder.
- Waveform capture: run with `--trace` to produce `build/tb_sim8_01.vcd`
  for Surfer; the web frontend does not yet stream waveforms.
- No physical SIM8-01 hardware or original tape binaries are available;
  all firmware is transcribed from the manuals (provenance in
  `spec/spec.md`).
