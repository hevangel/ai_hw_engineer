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

## Milestone 2: interconnect

| Step | Deliverable | Status |
|---|---|---|
| 1 | Routing graph: `scripts/export_graph.py` exports prjfreeman's `xc2064db` graph (spec R3) to `src/xc2064_graph.json` | done |
| 2 | `scripts/gen_routing.py` -> `src/xc2064_route.sv` + `src/xc2064_route_index.json`: label-propagation net resolution and sink multiplexers (spec section 9) | done |
| 3 | `xc2064_blocks.sv` (milestone-1 top, block pins as ports) and `xc2064.sv` (full chip: blocks + interconnect); start-up waits for settled labels (A14) | done |
| 4 | Oracles: TEST1.LCA nets, union-find over the graph for TEST1 and nine XACT bitstreams, pin-level designs (`scripts/xc2064_designs.py`) | done |

Design decisions:

- The interconnect is resolved, not simulated as pass transistors: a static configuration
  makes each net a connected component with one driver, so a label per segment and a
  multiplexer per sink reproduce the logic function without bidirectional nets.
- Labels propagate during loading; because loading after a clear only switches connections
  on, no extra settle phase is needed in practice (A14 guards the start-up).
- The graph is committed as data (like the bit map), so regressions do not run third-party
  code; `export_graph.py` regenerates it from a prjfreeman checkout.

## Milestone 3: readback, oscillator, interconnect delay

| Step | Deliverable | Status |
|---|---|---|
| 1 | Readback state machine in `xc2064_config.sv` (M0/RTRIG, CCLK, M1/RDATA; options; formal invariants) | done |
| 2 | Crystal oscillator amplifier in `xc2064.sv`, ACLK code 63 as an extra source in `gen_routing.py` | done |
| 3 | `scripts/xc2064_timing.py`: Elmore model, fit to XACT TEST1 net delays (`src/xc2064_delay_params.json`), per-sink report | done |
| 4 | `XC2064_TIMING` transport delays on every interconnect sink, loaded by the testbench | done |

## Open

- Storage-element/IOB-input states in readback data (bit positions unknown).
- CLB, IOB and clock-buffer delays in timing simulation; speed-grade scaling.
- Re-run of the flow in the project Docker image.

The Rust synthesis/place/route/bitstream tools are a separate later workstream.
