# Am29501 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29501/`.

1. **Oracle model first** (`scripts/generate_oracle.py`): a Python model
   of the full chip — the 29-bit control decode (port output muxes,
   six register source muxes, ALU operand muxes), the 8-bit ALU with
   its four arithmetic operations realized through one effective
   adder (R + S + CIN; R + ~S + ~CIN for both true-borrow subtractions;
   R + 0 + CIN), carry modes with their COUT/P/G overrides, logic
   operations, status pins (OVR from the MSB carry pair, SE_OUT from
   the S operand MSB, ZERO), and the six register commits per CP edge.
   The `--check-table` guard pins the datasheet's printed contract:
   the Control Input Function Tables 1-11 encodings (no worked-example
   examples exist in this datasheet — the tables are the printed
   contract) plus the functional-description flows (DIO→A1→MIO→A2→ALU
   steering, the six-register ring, two-slice 16-bit cascade with
   inhibit/normal carry modes, the sign-extend operand path).
2. **Independent arithmetic assertions**: random rows check the ALU
   result, COUT, P/G and OVR against independent Python integer
   arithmetic (mod-256 two's-complement), never against the model.
3. **RTL** (`src/amd_am29501a.sv`): one module; port output muxes with
   the `*_o`/`*_oe_o` pad split for DIO/MIO, the shared combinational
   ALU and status pins, six register commits on CP rising edges, and
   `ifdef FORMAL` observation. 29 instruction bits as one `i_i[28:0]`
   bus.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   over generated vectors (all table encodings, directed flows,
   two-slice cascade sequences, seeded random sweeps with independent
   checks); SymbiYosys bmc + cover (the Am29325's clk2fflogic
   configuration; k-induction not attempted — documented limitation);
   yosys `check -assert`.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README rows for #182/#231, design index, evidence on #169's
   sibling issues #182/#231, project fields.
