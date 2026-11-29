# Report: Intel 80386SX profile

The 386SX uses the shared execution core. Its architectural evidence (physical-capture replay, software lockstep) is in the [386DX report](../../intel_80386dx/report/final_report.md). This report covers the SX-specific part: the 16-bit bus unit `intel_80386sx_bus` and the chip top `intel_80386sx`.

## Verification

| Check | Result |
| --- | --- |
| Lint (`verilator -Wall`, top `intel_80386sx`) | pass |
| Synthesis (Yosys 0.69) | `intel_80386sx_bus`: pass, 783 generic cells |
| Software at the pins: Bochs BIOS POST + FreeDOS boot from reset (`dos-sx`) | 29,255,566 instructions, 358 hardware interrupts, **0 mismatches**; 87,845,161 bus cycles |
| Software at the pins: HIMEMX + JEMM386, protected mode, paging, V86 (`jemm-sx-skip`) | 19,133,788 instructions, 150 hardware interrupts, **0 mismatches**; 59,697,394 bus cycles |

**Method.** The lockstep bench (`tb/tb_trace.cpp`, built with `scripts/build_trace.sh sx`) drives the SX pins:

- **Responder.** A memory and I/O model answers each cycle after 0–2 wait states, taken from an LFSR.
- **Write lanes.** Writes are committed from D15–D0 under BHE#/BLE#.
- **Read data.** Each read returns the addressed bytes on their lanes. For INTA cycles it returns the traced vector on D7–D0.

The bench checks the architectural state at every instruction boundary and the effect of every write. It also checks each I/O cycle against the Bochs trace. A wrong lane, byte enable, split, address or INTA/halt cycle therefore shows up as a state, memory or I/O mismatch.

**Address space.** Bochs runs with 15 MB of RAM for SX scenarios. The SX's 24-bit address puts the reset vector at FFFFF0h, so the bench maps the BIOS ROM at FF0000h–FFFFFFh.

## Not verified

- **Physical timing.** Bus timing against a physical 386SX or board trace (T-state counts, the CLK2 phase, idle states between INTA cycles).
- **Pipelining.** NA# address pipelining (B1); not built.
- **Coprocessor.** The 80387SX coprocessor interface; not built.
- **HOLD.** HOLD/HLDA arbitration: the bench never asserts HOLD.
