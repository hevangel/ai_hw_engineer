# Implementation plan

## Goal

A faithful functional model of the Intel SIM8-01 board (issue #448):
8008-1 CPU, 2K PROM sockets, 1K RAM, 2-in/4-out ports with TTY
interface, running original Intel programs from the MCS-8 manuals.

## Steps

1. Tooling: write `scripts/asm8008.py` (8008 assembler; opcode table
   generated from `design/intel_mcs8/intel_8008/spec/opcode_ledger.md`),
   plus a small paper-tape encoder for the monitor's octal load format.
   - Validate on known byte sequences from the manual's listings
     (cross-check the printed byte columns where legible).
2. Firmware images: transcribe the Intel listings:
   - Bootstrap loader monitor A0860/A0861/A0862 (Rev 2 listing) and
     A0860/A0861/A0863 (Nov 73 listing) -> 3x256-byte PROM images.
   - Example programs A0800, A0801, A0802 -> RAM-loadable images and
     paper tape images.
   - Keep transcriptions in `spec/reference/` (Markdown) with lines
     marked from the source scan pages.
3. RTL (`src/`):
   - `sim8_01.sv`: board top. Instantiates `intel_8008_native`
     (BOOT_STOPPED=1), the SIM8-01-style 3404 latch / 3205 state
     decoder address path, memory decode (factory map, parameterized),
     I/O decode (2 in / 4 out, complementing output latches), READY
     single-step input, interrupt latch with jumper-B paths, and the
     TTY serial engine (110 baud, 500 kHz clock).
   - `tty_interface.sv`: receive line (mark/space) engine, transmit
     sampler, start-character edge interrupt generation, tape reader
     control; byte-level host access hooks.
   - `sim8_01_pkg.sv`: parameters, port assignments, tape format.
4. Testbench (`tb/`):
   - `tb_panel.sv`: host-style stepping, memory poke, READY step,
     interrupt jam (RST then NOP).
   - `tb_monitor.sv`: full boot + tape load + execute of A0800/
     A0801/A0802; TTY output capture; asserts documented behavior.
   - `tb_sim8_path.sv`: 3205/3404 address path equivalence check.
5. Host (`host/`): C++ Verilator harness (line protocol like micral_n)
   + Python web server, ASR-33 panel (keyboard/printer/tape), VCD
   generation for Surfer.
6. Verification scripts (`scripts/`): run_lint.sh, run_sim.sh,
   run_synth.sh, run_all.sh, run_host.sh.
7. Docs: member README, system index update, final report with commands,
   evidence and limits.

## Verification gates

- Assembly: every transcribed program produces the exact byte counts
  expected from instruction lengths in the ledger; instructions are
  cross-checked against printed octal columns in the manual where OCR
  allows.
- Boot: monitor shows prompt after the documented interrupt procedure.
- Load: tape image of A0802 loads to bank 0 and executes with no
  error output; memory image matches expectations.
- TTY: echo program sends a known line; timing measured against
  9.09 ms per bit at 500 kHz.
- Lint: `verilator --lint-only -Wall`.
- Synthesis: Yosys `synth` without errors.
