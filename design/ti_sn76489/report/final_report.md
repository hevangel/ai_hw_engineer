# Verification report: ti_sn76489an

Command: `sh design/ti_sn76489/scripts/run_all.sh`. Tools: Verilator 5.020,
Yosys 0.33, SymbiYosys (YosysHQ WASM package) with yices; the project image
and its newer releases were not used.

| Check | Result |
|---|---|
| `verilator --lint-only -Wall` | clean |
| `tb/sn_harness.cpp` | 300 tone periods, 16 levels, 8 noise modes, 0 failures |
| Formal bmc / prove / cover | PASS / PASS / PASS |
| Yosys synthesis | about 1.1k generic cells, no latches |

No comparison with a physical chip; see the ledger in
[spec.md](../spec/spec.md).
