# Implementation plan: XC2064

Issue: [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343).
Contract: [spec/spec.md](../spec/spec.md).

## Milestone 1 (this change): configuration, memory, logic and I/O blocks

| Step | Deliverable | Status |
|---|---|---|
| 1 | Source collection and member ledger (spec sections 2-3) | done |
| 2 | `xc2064_pkg.sv`: sizes, mode codes, decoded field types, PLCC-68 IOB pin/edge tables | done |
| 3 | `scripts/gen_cfg_map.py` -> `xc2064_cfg_map.sv`: positions from the R2 bit map, polarities from spec section 6 | done |
| 4 | `xc2064_config.sv`: initialization, clear, mode sampling, framing, length count, start-up, five configuration modes, daisy chain, abort, reprogram, power-down | done |
| 5 | `xc2064_clb.sv`, `xc2064_iob.sv` primitives | done |
| 6 | `xc2064.sv`: PLCC-68 pin model plus routing-abstracted fabric ports | done |
| 7 | Oracle and testbench (see [testplan](testplan.md)); formal ([formal plan](formal_plan.md)); Yosys synthesis | done |

Design decisions:

- One flat 11,360-bit memory (`cfg[f*71+p]`) mirrors the device, where bits sit next to the
  logic they control (R1); decoding is a fixed wiring generated from the bit map.
- Configuration logic runs on one model reference clock with synchronized pins; user
  logic keeps its own asynchronous clocks and latches.
- Decoded configurations are exported as flat vectors because Yosys mis-sizes packed arrays
  of package structs.

## Milestone 2 (open on the issue): interconnect

1. Build a node/edge model of the XC2064 routing from the R2 bit map: local and long lines,
   8-pin switch matrices (20 switches each), PIPs, direct connections, bidirectional
   buffers, global/alternate buffers, the CLB input multiplexers (two-level, 5 bits), the
   IOB O/T/edge-clock multiplexers and the K multiplexer.
2. Resolve nets from the configuration once DONE is reached (static after configuration)
   and drive the CLB/IOB block pins from them, replacing the fabric ports.
3. Oracle: compare the nets resolved from TEST1.RBT with the `Addnet`/`Program` records of
   TEST1.LCA, then run TEST1 and further XACT designs pin-to-pin.
4. Readback and the crystal oscillator.

The Rust synthesis/place/route/bitstream tools are a separate later workstream.
