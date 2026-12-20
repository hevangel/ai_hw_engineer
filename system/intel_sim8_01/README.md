# Intel SIM8-01

The SIM8-01 is Intel's first development board for the 8008 (MCS-8
microcomputer set), introduced in 1972. It is a single-board
microcomputer built around an 8008-1 CPU, 2K x 8 of PROM sockets
(1702/1702A), 1K x 8 of static RAM (1101), two input ports, four
output ports and an ASR-33 teletype interface, with the breadboard
expansion area and the MP7-03 PROM programmer option.

This repository contains a functional RTL model of the board
(`src/sim8_01.sv` + `src/tty_interface.sv`) reusing the verified
`intel_8008` design for the CPU (issue #318), with 500 kHz clocking,
the documented 110 baud teletype timing and the monitor/start
procedure of the MCS-8 manuals. Original Intel firmware (bootstrap
loader monitor A0860-A0862, example programs A0800/A0801/A0802) is
transcribed from the MCS-8 User's Manual (Rev 2, Nov 1972 and Rev 4,
Nov 1973) and assembled with `scripts/asm8008.py`.

## Status

- Board RTL + teletype interface implemented; Verilator lint clean.
- Primitive board testbench passes (reset/STOPPED, interrupt-jam RST
  start, NOP-jam continue, READY single-step, TTY frame plumbing).
- Assembler + firmware images generated (monitor 741 bytes, A0800,
  A0801, A0802).
- Host simulator and web frontend scaffolded (host/server.py,
  host/web/). Boot to monitor prompt is exercised; end-to-end tape
  loading and example-program execution still under verification in
  the current revision.

## Quick start

```
# lint + simulation testbench
sh scripts/run_lint.sh
sh scripts/run_sim.sh

# assemble firmware images (run from this folder)
python3 scripts/asm8008.py firmware/monitor_a0862.asm build/monitor_a0862.hex
python3 scripts/asm8008.py firmware/a0802_ramtest.asm build/a0802_ramtest.hex
python3 scripts/make_tape.py build/a0802_ramtest.hex build/a0802_ramtest.tape

# host simulator + web panel
sh scripts/run_host.sh
python3 host/server.py     # http://127.0.0.1:8082/
```

## Sources

- Intel MCS-8 User's Manual, Rev 4, Nov 1973 (section VII: SIM8-01,
  Appendix IV: ASR-33 modifications, Appendix V: firmware listings).
- Intel MCS-8 User's Manual, Rev 2, Nov 1972 (section IX: bootstrap
  loader procedure A0860-A0862).
- Chip design: `design/intel_mcs8/intel_8008/`.

## Web interface and waveform

The host frontend provides an ASR-33 panel (keyboard/printer, paper
tape reader) and memory/register readout. Waveform capture runs in
batch mode: build with `--trace` and inspect `build/tb_sim8_01.vcd`
with Surfer. Interactive waveform serving is not part of the current
frontend.

![SIM8-01 web frontend](assets/screenshot.png)
