# Report: Intel 80386SX profile

The 386SX uses the shared execution core. Its architectural evidence (physical-capture replay, software lockstep) is in the [386DX report](../../intel_80386dx/report/final_report.md). This report covers the SX-specific part: the 16-bit bus unit `intel_80386sx_bus` and the chip top `intel_80386sx`.

## Verification

| Check | Result |
| --- | --- |
| Lint (`verilator -Wall`, top `intel_80386sx`) | pass |
| Synthesis (Yosys 0.69) | `intel_80386sx_bus`: pass, 1,380 generic cells; shared prefetch queue `intel_80386_pfq` 3,083 |
| Software at the pins: Bochs BIOS POST + FreeDOS boot from reset (`dos-sx`) | 29,278,746 instructions, 358 hardware interrupts, **0 mismatches**; 87,856,607 bus cycles, 18,091,849 of them NA#-pipelined (5,802,119 across transactions) |
| Software at the pins: HIMEMX + JEMM386, protected mode, paging, V86 (`jemm-sx-skip`) | 19,156,977 instructions, 150 hardware interrupts, **0 mismatches**; 60,949,477 bus cycles (12,754,078 pipelined, 3,900,423 across transactions) |
| Software at the pins with an 80387 on the native protocol: FPUTEST, FPUENV and Lua (`fpu-sx-skip`) | 63,887,552 instructions, 76,861 ESC/WAIT, **0 mismatches**; 208,595,485 bus cycles (45,675,779 pipelined, 14,931,540 across transactions) |
| Software at the pins: DRTEST, PMDBG, V86DBG, DEBUG.COM (`debug-sx-skip`) | 14,133,417 instructions, 45 #DB, **0 mismatches**; 44,223,014 bus cycles (9,471,585 pipelined, 3,097,291 across transactions) |
| Software at the pins: MFTEST, #MF with ERROR# wired (`mf-sx-skip`) | 2,150,960 instructions, 3 #MF, **0 mismatches**; 6,744,378 bus cycles (1,458,390 pipelined, 480,738 across transactions) |
| Read integrity (every core read checked against the memory model) | 0 errors in all SX runs |

**Method.** The lockstep bench (`tb/tb_trace.cpp`, built with `scripts/build_trace.sh sx`) drives the SX pins:

- **Responder.** A memory and I/O model answers each cycle after 0–2 wait states, taken from an LFSR.
- **Write lanes.** Writes are committed from D15–D0 under BHE#/BLE#.
- **Read data.** Each read returns the addressed bytes on their lanes. For INTA cycles it returns the traced vector on D7–D0.

The bench checks the architectural state at every instruction boundary and the effect of every write. It also checks each I/O cycle against the Bochs trace. A wrong lane, byte enable, split, address or INTA/halt cycle therefore shows up as a state, memory or I/O mismatch.

**Address space.** Bochs runs with 15 MB of RAM for SX scenarios. The SX's 24-bit address puts the reset vector at FFFFF0h, so the bench maps the BIOS ROM at FF0000h–FFFFFFh.

## Not verified

- **Physical timing.** Bus timing against a physical 386SX or board trace (T-state counts, the CLK2 phase, idle states between INTA cycles).
- **Pipelining.** NA# pipelining is built within a transaction (B1) and, for prefetches from the queue, across transactions (Q1–Q4); the bench asserts NA# at random in T2. Data cycles are not pipelined across transactions.
- **Coprocessor.** The 386SX side of the native protocol is built and run with an 80387 model (A23 selects the coprocessor at 8000F8h). A separate 80387SX profile with its 16-bit interface is not built.
- **HOLD.** HOLD/HLDA arbitration: the bench never asserts HOLD.
