# Mark-8 implementation plan

Issue: [hevangel/ai_hw_engineer#449](https://github.com/hevangel/ai_hw_engineer/issues/449)
Branch/worktree: `system/mark_8` in `worktree/mark-8`.

## Goal

Reconstruct the July 1974 Mark-8 (Intel 8008) minicomputer as a SystemVerilog
system that reuses the repository's tested 8008 CPU, models the Mark-8 board
logic around it, and exposes a browser front panel driven only by the RTL
simulation.

## Approach

1. **Research before RTL.** Read the Radio-Electronics article and the
   construction booklet, extract the board list, clock, memory map, I/O
   decoding, panel controls and interrupt behavior, and record them in
   [`spec/spec.md`](../spec/spec.md) with a feature classification
   (VERIFIED / CORROBORATED / INFERRED / APPROXIMATED / UNKNOWN) and an
   assumption ledger.
2. **Reuse the CPU, do not fork it.** Instantiate `intel_8008_native` from
   [`design/intel_mcs8/intel_8008`](../../../design/intel_mcs8/intel_8008/README.md).
   If the CPU misbehaves, reproduce it on the 8008 design's own regression and
   report it there; do not silently patch the CPU inside this system.
3. **Model the Mark-8 boards in one system module** (`src/mark8.sv`):
   - SN74193-style HI/LO address latches that the panel can jam, with manual
     14-bit increment on DEPOSIT/EXAMINE (HI bits 7:6 are cycle-control bits).
   - 4 KiB of 1101-style RAM (four fully populated 1 KiB boards) decoded from
     `addr[11:8]`; above `0FFF` reads return 0 and writes are ignored.
   - SN7442 I/O decoding for two input ports, seven output latches and the
     interrupt instruction port (the switch register).
   - A T1I interrupt latch that holds the switch-register instruction byte for
     the whole interrupt cycle.
   - RUN/STEP/park control around the CPU `READY` input, and the 32-LED
     readout (HI, LO, memory data, output port 0).
4. **Verify in layers** (`plans/testplan.md`): strict Verilator lint, a
   self-checking panel testbench, Yosys synthesis, the host panel build, and
   an HTTP backend test.
5. **Host interface.** `host/simulator.cpp` wraps the RTL in a persistent
   Verilator model with a private line protocol; `host/server.py` serves the
   static panel and translates browser actions into that protocol. The browser
   code (`host/web/`) only renders state and sends switch/button events; it
   contains no CPU, memory or peripheral emulation.

## Layout

```
system/mark_8/
├── README.md
├── assets/web-interface.jpg      real browser capture of the running panel
├── host/
│   ├── simulator.cpp            Verilator line-protocol driver
│   ├── server.py                HTTP API + static file server
│   └── web/                     index.html, style.css, app.js
├── plans/                       this plan and the test plan
├── report/final_report.md       commands, results and limitations
├── spec/
│   ├── spec.md                  sourced specification and assumption ledger
│   └── reference/README.md       where to obtain the copyrighted references
├── src/mark8.sv                 system RTL
├── tb/tb_panel.sv               self-checking panel/interrupt/memory testbench
└── scripts/                     lint, sim, synth, panel build, server, run_all
```

## Milestones

1. Sourced specification and assumption ledger.
2. RTL with manual control, memory, I/O and interrupt.
3. Panel testbench passing, strict lint and synthesis clean.
4. Host simulator, HTTP server and browser panel.
5. Backend test, screenshot, README and final report.
6. Full `scripts/run_all.sh` pass, PR and issue evidence update.
