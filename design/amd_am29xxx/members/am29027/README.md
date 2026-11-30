# Am29027 — floating-point accelerator

Implementation of the AMD Am29027 floating-point arithmetic accelerator
(SYSCTL timing, Am29000/Am29050 bus interface), verified against an
exact-rational external oracle.

## History and significance

The Am29027 (AMD Publication # 09114 Rev. C Amendment /0, October 1989;
first documented in the 1989 datasheet and carried in the 1990 *29K
Family Data Book*, pages 1-111..1-183) is AMD's floating-point
arithmetic accelerator for the 29K RISC family. It connects directly to
the Am29000 processor's data and address buses, executes 57 arithmetic
and logic instructions on three floating-point formats (IEEE 754 single
and double, DEC D/G, IBM 370 H/D) plus 32/64-bit two's-complement
integers, and provides flow-through and pipelined operation timing with
a 4-entry pipeline. Its master/slave compare mode allows two devices to
check each other for fault-detection — a distinctive reliability feature
of the Am29xxx family. First-introduced year: **1989** (datasheet
publication; sourced from the document itself).

It matters for this series because it is the floating-point companion
of the Am29000 CPU (member am29000): a system integrating the 29K core
needs the 29027 for hardware FP, and its three-format support makes it
a demanding floating-point datapath contract (IEEE, DEC and IBM
encodings, denormals, reserved operands, gradual underflow, four
rounding controls per format family).

## What is implemented

- Combinational ALU core (`src/amd_am29027_alu.sv`): all 13 FP base
  operations, 8 integer base operations, MOVE P, input sign-change
  blocks (Table 10), output sign block (Table 6), on-chip constants
  (Tables 7-8), IEEE/DEC/IBM encoders with SAT/TRP/BU/SU/BS/AP controls,
  Table 11 flag organization.
- Bus pipeline (`src/amd_am29027.sv`): transaction decode, temp/working
  operand registers, RF with per-slot precisions, mode/status registers
  with latching exceptions, flow-through and pipelined timing,
  save-state sequence, master/slave compare and halt.
- External oracle (`scripts/generate_oracle.py`): exact-rational
  reference model over decoded register words + a cycle-accurate bus
  simulation, with a Table transcription self-check.

## Verification status

- ALU differential vs the exact-rational oracle: **0 failures** across
  250,000 fresh cases with fully randomized functional sign-change
  fields (plus the historical 350,000+ directed-row sweep): both
  families, all format pairs, mixed precisions, all rounding modes,
  boundary-biased stimulus.
- Bus lockstep: **TEST PASSED** — 2,740 transaction cases / 28,041
  output checks, 0 failures (`report/final_report.md` records the four
  fixes that closed the last corner).
- Lint clean (`verilator --lint-only -Wall`).
- Formal/synthesis: the full Yosys chain on the sv2v-converted design
  completes with 0 errors (~7.4 h wall in-container, proc-dominated,
  ~19.8 GB peak) after two frontend fixes (pure-argument helper
  functions; packed multidimensional pipe/RF arrays); logic mapping
  (abc) and the bmc itself remain unrun — documented runtime limits,
  not proof failures.

See `report/final_report.md` for the full evidence, assumption ledger
and reproductions; `spec/spec.md` for the derived contract.

## Layout

- `spec/spec.md` — derived specification (datasheet contract + model).
- `src/`, `tb/` — RTL and testbenches.
- `formal/` — SBY tasks (bmc/cover; the Yosys elaboration completes,
  the bmc itself remains unrun, see the verification status above).
- `scripts/` — oracle, vector generators, verification entry points.
- `references/` — datasheet provenance (SHA256; rendered pages in the
  ignored `work/am29xxx_refs/`).
- `report/final_report.md` — verification evidence and limits.
