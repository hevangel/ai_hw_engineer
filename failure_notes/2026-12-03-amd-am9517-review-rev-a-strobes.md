# 2026-12-03 — Am9517 / Am9517A review: REV_A status/demand divergence and multi-clock CPU strobes

## What broke and how it was observed

An external code and datasheet review of `design/amd_am9517/` (at commit
`b851715e`), backed by a standalone Verilator probe harness comparing the 1979
Am9517 datasheet (`DS79`), 1979 application brief (`APP79`), 1980 Am9517A
datasheet (`DS80`), and MAME's `am9517a.cpp`, identified three behavioral
defects and four documentation/verification gaps:

1. **HIGH — Spurious `REV_A=1` status-register divergence:** `src/amd_am9517.sv`
   changed status bits 7:4 from `hardware_request` to `eligible` under
   `REV_A=1`, hiding masked active DREQ inputs and exposing software requests.
   Both `DS79` and `DS80` print the identical sentence ("Bits 4-7 are set
   whenever their corresponding channel is requesting service."), `APP79 5-32`
   explicitly defines these bits as the four DREQ inputs, and MAME's Am9517A
   model matches `hardware_request`.
2. **MEDIUM — Missing `REV_A=1` demand+autoinitialize DREQ edge rule:** Under
   `REV_A=1`, holding DREQ active through TC in demand mode with autoinitialize
   restarted DMA continuously (40 transfers / 20 TCs in 200 clocks for count 1)
   instead of waiting for a new active-going DREQ edge as required by `DS80
   7-138` (2 transfers / 1 TC).
3. **MEDIUM — Level-sampled CPU strobes:** `cpu_read` and `cpu_write` acted on
   every clock `ior_n`/`iow_n` was low, so a 2- or 3-clock write strobe wrote
   the same byte twice (`1212h` instead of `1234h`) and a 2-clock read strobe
   double-toggled the byte pointer (`34h, 34h` instead of `34h, 12h`), violating
   `DS80 7-136` ("require a rising WR edge following each data byte transfer").
4. **MEDIUM/LOW — Spec & verification gaps:** `A5` described `DS79`/`APP79`
   word-count prose as ambiguous instead of quoting the exact `DS79`/`APP79` vs
   `DS80` difference; verify ignoring READY lacked an assumption ledger entry
   (`A8`); `REV_A=1` had no formal tasks, no shared `tb_top` run, and no
   synthesis run; and reports had a stale line reference for the FSM default.

## Root cause (why verification missed it)

- The `REV_A=1` spec section was drafted from `DS80` in isolation without a
  sentence-by-sentence diff against `DS79`/`APP79`. The only `REV_A=1` tests in
  `tb_top_a.sv` and the `REV_A` formal assertion were written from the same
  misreading, and `amd_am9517.sby` never even ran with `REV_A=1`.
- No test held DREQ active through a demand-mode autoinitialized TC to check
  whether service restarted without a new DREQ edge.
- Every simulation bench (`tb_top`, `tb_top_a`, `tb_firmware`, `tb_cascade`,
  `tb_uvm`) drove exactly 1-clock CPU strobes, and the 1-clock strobe contract
  from `design/intel_8237/spec/spec.md` was omitted when adapting the Am9517
  spec.

## Fix and re-verification

- **Status bits 7:4:** Removed the `REV_A` branch so both revisions return
  `{hardware_request, status_q}`; updated `amd_am9517_props.sv`, `tb_top_a.sv`,
  and `spec/spec.md`.
- **Demand+autoinitialize (`REV_A=1`):** Added per-channel `demand_wait_edge_q`
  set on demand+autoinit completion while `hardware_request[ch]` is active,
  cleared when `hardware_request[ch]` goes inactive (or on mode write/reset),
  and gating hardware eligibility under `REV_A=1`. Added formal assertions,
  formal cover (`cover_a`), and a 200-clock directed test in `tb_top_a.sv`.
- **Trailing-edge CPU strobes:** Registered pending CPU read/write strobes and
  committed once on the trailing (rising) strobe edge while `!hlda`, fixing
  multi-clock `iow_n`/`ior_n` strobes for both revisions. (Formal BMC caught an
  initial corner case where `hlda` rising during an active strobe could commit
  `command_q` into `S1`; gating commits with `!hlda` resolved it.)
- **Spec, reports, and `REV_A=1` verification:** Rewrote `A5` and
  `references/README.md` with verbatim `DS79`/`APP79`/`DS80` quotes (retaining
  DS80 N-1/FFFFh for both revisions per spec-owner decision), added `A8` for
  verify ignoring READY, added `bmc_a`/`prove_a`/`cover_a` SBY tasks,
  parameterized `tb_top` to run against both `REV_A=0` and `REV_A=1`, added
  `REV_A=1` lint and Yosys synthesis, and updated report line references.
- **Re-verification:** Verified the external review probes (P1–P4) for both
  `REV_A=0` and `REV_A=1`, and ran the full `scripts/run_all.sh` flow in
  `hevangel/ai-hw-engineer:latest` (lint, 6 SBY formal tasks including
  unbounded PDR and covers for both revisions, Verilator + xezim native/directed
  sims, UVM, 152 original STUP/SDMA firmware cases, 32 cascade cases, coverage,
  and Yosys synthesis for both revisions).

## Prevention

- When adding a revision parameter (`REV_A` or similar), perform a direct
  side-by-side comparison of the base and revised datasheets before inventing a
  parameter branch, and qualify the non-default parameter with its own formal
  tasks (`chparam`), shared regression run, and synthesis check.
- Test multi-clock CPU bus strobes (width 1, 2, 3+) in peripheral testbenches
  whenever the datasheet specifies edge-qualified register access.
- Test demand/autoinitialize modes with requests held continuously active across
  terminal count, not only with requests deasserted before TC.
