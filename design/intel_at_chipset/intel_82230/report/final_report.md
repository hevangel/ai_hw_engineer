# Intel 82230 Final Verification Report

## Scope

RTL implementation and verification of `intel_82230` (control plane of the Intel 82230/82231 AT-compatible chipset) under `design/intel_at_chipset/intel_82230/`.

- **Tracking:** `hevangel/ai_engineer#298` (parent `#203`).
- **Reused RTL:** `design/intel_8259/src/intel_8259.sv` (×2, unmodified).

## Verification Results

All checks run via `design/intel_at_chipset/scripts/run_all.sh` inside `hevangel/ai-hw-engineer:latest`:

| Gate | Command / Config | Result |
| --- | --- | --- |
| Lint | `scripts/run_lint.sh` (`verilator --lint-only -Wall`) | PASS |
| Formal BMC | `formal/intel_82230.sby` (`bmc`, depth 12, `smtbmc yices`) | `DONE (PASS, rc=0)` |
| Formal Cover | `formal/intel_82230.sby` (`cover`, depth 16, `smtbmc yices`) | `DONE (PASS, rc=0)` |
| Integration Sim | `scripts/run_sim.sh` (`tb/tb_at_chipset.cpp`) | PASS (bus decode, CMOS/NMI mask, dual 8259A cascade, 80287 `IRQ13`/`F0h` clear) |
| Synthesis | `scripts/run_synth.sh` (Yosys generic, `check -assert`) | PASS — 532 wires, 123 public wires, 34 ports, 497 local cells, 0 `$dlatch` |

## Formal Harness Note

In `formal/intel_82230.sby`, `intel_8259.sv` is read with `read_verilog -sv` so its standalone `intel_8259_props` formal sub-module is not pulled into the top-level 82230 formal harness; `intel_82230.sv` and `intel_82230_props.sv` are read with `read -formal`.

## Known Limits & Assumptions

- Verified as a standalone digital AT-compatible pair (`82230` + `82231`) against Intel *240017-002* functional contracts; analog crystal startup and pin skew are out of scope.
- Port `70h/71h` implements the 64-byte CMOS RAM, NMI mask bit, and status registers `0Ah..0Dh` (`VRT=1`); full MC146818 calendar alarm/SQW oscillation is verified separately in `design/motorola_mc146818/`.
- GitHub Project field updates (`ai_engineer` project) and cross-repo issue transfer are blocked in this environment with `GraphQL: Resource not accessible by integration`.
