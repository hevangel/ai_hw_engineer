# Am29524 / Am29525 Implementation Plan

1. **Shared Parameterized RTL (`src/amd_am29524.sv`)**
   - Parameter `VARIANT_9525 = 1'b0` switches stack depth `DEPTH = VARIANT_9525 ? 8 : 7` and switches MUX slots `4'd7` (`8'h00` Zero vs `A7`) and `4'd15` (`d_i` feedthrough vs `B7`).
   - Use two flat registers `a0_q..a6_q` (+ `a7_q`), `b0_q..b6_q` (+ `b7_q`) or packed byte vectors sliced explicitly with a `case` statement so Verilator `-Wall` and Yosys 0.71 produce zero lint warnings and exact flop counts (`112` for Am29524, `128` for Am29525).
   - Expose formal inspection ports `form_a0_o..` or packed `form_a_o [63:0]` / `form_b_o [63:0]` under `` `ifdef FORMAL ``.
2. **Sibling Member Delegation (`members/am29525/`)**
   - `amd_am29525.sv` wraps `amd_am29524 #(.VARIANT_9525(1'b1))` directly so both chips verify one shared RTL source under separate top modules, formal runs, lockstep simulation traces, and synthesis checks.
3. **Verification Gates**
   - Oracle `--check-table` + independent reference trace (`scripts/generate_oracle.py`).
   - `verilator --lint-only -Wall`.
   - SBY `bmc`, `prove` (1-step k-induction via structural shadow), and `cover` (`smtbmc z3`).
   - Yosys synthesis (`synth -top ...; check -assert; stat`).
