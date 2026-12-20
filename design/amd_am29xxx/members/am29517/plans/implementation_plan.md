# Am29517 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29517/`. The independent-clock Am29516
variant is the sibling member (shared datapath contract, separate
verification suite).

1. **Contract**: the Am29C516A/Am29C517A datasheet (Publication #
   09130 Rev B, February 1988) — the Am29C517A half (single CLK with
   active-LOW ENX/ENY/ENP register enables) is this variant's
   architecture; the 1986 handbook's Am29516/17 chapter is the
   bipolar provenance. Datapath identical to the Am29516 sibling.
2. **Oracle** (`scripts/generate_oracle.py`): the single-clock model
   — enable-gated commits at the CLK rising edge (ENX = X + X_M +
   RND, ENY = Y + Y_M + RND, ENP = the entire product; RND captures
   when either input enable is LOW), the shared multiply/FA/round
   contract, FT feedthrough, and the two three-state ports.
   `--check-table` pins the multiply modes, the FA transform, rounding,
   ports, and every enable class (load-x-only, load-y-only, ENP only,
   hold-all, ENP-without-edge).
3. **RTL** (`src/amd_am29517.sv`): one module; the enable-gated
   register block, the shared multiply/FA/round datapath, FT
   feedthrough, pad-split ports, and `ifdef FORMAL` observation.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed enable/format/rounding rows + seeded random rows); formal
   bmc/prove/cover (structural shadow with the same clock/enable-to-D
   structure, initial-state alignment assume, independently recomputed
   D expressions); yosys `check -assert` synthesis with `-noabc`.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #234, project fields.
