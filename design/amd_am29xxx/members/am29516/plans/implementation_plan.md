# Am29516 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29516/`. The single-clock Am29517 variant
is the sibling member (same datapath contract, separate verification).

1. **Contract**: the Am29C516A/Am29C517A datasheet (Publication #
   09130 Rev B, February 1988) is the functional contract of record
   for the bipolar Am29516 (fetched from bitsavers `_dataSheets/`;
   16 scanned pages rendered and transcribed — see
   `references/README.md`). The 1986 *Am29500 Family Handbook*
   one-page Am29516/17 chapter is the bipolar provenance and agrees
   with the CMOS datasheet's architecture.
2. **Oracle first** (`scripts/generate_oracle.py`): a Python model of
   the independent-clock variant — input registers with registered
   XM/YM mode controls, the RND control register clocked by the
   CLKX|CLKY OR gate (a CLKY rise while CLKX is held HIGH produces no
   OR edge and no RND capture — block-diagram semantics), the exact
   per-mode 32-bit multiply, the FA transform (MSP doubled, product
   sign replicated in the LSP MSB), rounding after format adjust, FT
   feedthrough, and the two three-state ports. `--check-table` pins
   the multiply modes, the FA transform and its (−1)×(−1) footnote,
   rounding, port mux/enables, the commit rules, and the OR-gate
   subtlety. The random sweep is verified against exact Python integer
   arithmetic in both the pre-edge and post-edge views.
3. **RTL** (`src/amd_am29516.sv`): one module; the input/control
   registers, the mode-conditional exact multiply ($signed casts),
   FA/round, output registers with FT, and the pad-split ports with
   `ifdef FORMAL` observation.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed mode/format/rounding/FT/port rows + seeded random clock
   tuples); formal bmc/prove/cover (structural shadow with the same
   clock-to-D structure and independently recomputed D expressions —
   register equality asserted continuously, always-inductive; the
   derived CLKX|CLKY clock requires clk2fflogic in the formal script);
   yosys `check -assert` synthesis with `-noabc` (abc mapping of the
   16×16 array does not converge in practical time).
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #233, project fields.
