# Intel 82231 Final Verification Report

## Scope

RTL implementation and verification of `intel_82231` (timing, DMA, page register, and refresh/arbitration plane of the Intel 82230/82231 AT-compatible chipset) under `design/intel_at_chipset/intel_82231/`.

- **Tracking:** `hevangel/ai_engineer#299` (parent `#203`).
- **Reused RTL:** `design/intel_8253_8254/src/intel_8253_8254.sv` (`IS_8254=1`, unmodified) and `design/intel_8237/src/intel_8237.sv` (×2, unmodified).

## Verification Results

All checks run via `design/intel_at_chipset/scripts/run_all.sh` inside `hevangel/ai-hw-engineer:latest`:

| Gate | Command / Config | Result |
| --- | --- | --- |
| Lint | `scripts/run_lint.sh` (`verilator --lint-only -Wall -Wno-TIMESCALEMOD`) | PASS |
| Formal BMC | `formal/intel_82231.sby` (`bmc`, depth 12, `smtbmc yices`) | `DONE (PASS, rc=0)` |
| Formal Cover | `formal/intel_82231.sby` (`cover`, depth 16, `smtbmc yices`) | `DONE (PASS, rc=0)` |
| Integration Sim | `scripts/run_sim.sh` (`tb/tb_at_chipset.cpp`) | PASS (DMA page regs, PIT CH0→`IRQ0`, CH1 refresh toggle, CH2 speaker gate, DMA1 `DREQ1`→`HRQ`) |
| Synthesis | `scripts/run_synth.sh` (Yosys generic, `check -assert`) | PASS — 192 wires, 76 public wires, 21 ports, 145 local cells, 0 `$dlatch` |

## Formal & Lint Notes

- In `formal/intel_82231.sby`, `intel_8253_8254.sv` and `intel_8237.sv` are read with `read_verilog -sv` so their standalone formal harnesses are not pulled into the top-level 82231 formal run; `intel_82231.sv` and `intel_82231_props.sv` are read with `read -formal`.
- `scripts/run_lint.sh` passes `-Wno-TIMESCALEMOD` for `intel_82231` because the reused `intel_8253_8254.sv` does not carry a `` `timescale `` directive.

## Known Limits & Assumptions

- DRAM refresh request and toggle status are modeled digitally; physical RAS/CAS analog delays are out of scope.
- GitHub Project field updates (`ai_engineer` project) and cross-repo issue transfer are blocked in this environment with `GraphQL: Resource not accessible by integration`.
