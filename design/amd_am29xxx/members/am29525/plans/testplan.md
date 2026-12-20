# Am29525 Implementation & Verification Plan

- Wrap `amd_am29524 #(.VARIANT_9525(1'b1))` in `src/amd_am29525.sv` so one
  parameterized RTL source maintains both 7-deep (`Am29524`) and 8-deep
  (`Am29525`) members.
- Independently verify `VARIANT_9525=1` via:
  1. `generate_oracle.py --variant-9525 --check-table` (16-deep cascade
     flush `A0..A7 -> B0..B7`, independent A/B shift, Hold, slots 7 & 15).
  2. `verilator --lint-only -Wall --top-module amd_am29525`.
  3. `sby -f formal/amd_am29525.sby` (`bmc`, `prove`, `cover` via `smtbmc z3`).
  4. Lockstep C++ simulation (`tb_am29524_driver.cpp`) over directed
     16-deep sweeps + 4,000 pseudorandom vectors.
  5. Yosys synthesis (`synth -top amd_am29525; check -assert; stat`) verifying
     exact `128` flip-flops (`16 x 8`).
