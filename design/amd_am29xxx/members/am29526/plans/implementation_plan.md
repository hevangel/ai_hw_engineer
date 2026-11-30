# Am29526 / Am29527 / Am29528 / Am29529 Implementation Plan

1. **Shared Parameterized Combinational LUT (`src/amd_am29526.sv`)**
   - Parameters `IS_COS` (`0` = `-sin`, `1` = `-cos`) and `IS_LSB` (`0` = MS byte `[15:8]`, `1` = LS byte `[7:0]`).
   - Exact 2048×8 precomputed Q15 two's-complement lookup tables per `(IS_COS, IS_LSB)` inside `generate`, ensuring only the active 2048×8 table is elaborated per chip.
   - Output buffer enable `f_oe_o = (~e1_n_i) & e2_i & e3_i` matching `ABL-008`.
2. **Sibling Member Delegation (`am29527`, `am29528`, `am29529`)**
   - Each sibling member wraps `amd_am29526 #(.IS_COS(...), .IS_LSB(...))` with its own module name (`amd_am29527`, `amd_am29528`, `amd_am29529`), independent oracle checks, exhaustive 16,384-vector simulation, formal proofs, synthesis, and documentation.
