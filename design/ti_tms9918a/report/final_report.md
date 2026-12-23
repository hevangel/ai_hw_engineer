# Verification report: ti_tms9918a

Command: `sh design/ti_tms9918a/scripts/run_all.sh`. Tools used for these
results: Verilator 5.020, Yosys 0.33, SymbiYosys (YosysHQ WASM package) with
yices. The project image pins newer releases; it was not used for this run.

| Check | Result |
|---|---|
| `verilator --lint-only -Wall` | clean |
| `tb/vdp_harness.cpp` | 614 checks, 0 failures |
| Formal bmc / prove / cover | PASS / PASS / PASS |
| Yosys synthesis | about 2.4k generic cells, no latches |
| MAME comparison (SG-1000 system) | diagnostic: 15 checkpoints exact; games: 15 checkpoint screens pixel-exact within a few frames |

The `.sby` file uses `proc -norom`: Yosys 0.33 otherwise turns case tables
into ROMs that induction leaves unconstrained.

## Boundaries

No silicon or analog-video comparison; see the ledger in
[spec.md](../spec/spec.md). MAME is a third-party model, not a chip.
