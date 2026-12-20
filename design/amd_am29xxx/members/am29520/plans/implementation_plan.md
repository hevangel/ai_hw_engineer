# Am29520 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29520/`. The Am29521 overwrite variant
is the sibling member (shared datapath contract, separate
verification suite).

1. **Contract**: the HSP9520/9521 datasheet (Harris, Feb 1994) — the
   pin-for-pin compatible replacement for the AM29520/29521 — supplies
   the full instruction-control table (Table 1), register-select table
   (Table 2) and pin list; the AMD 1986 one-pager chapter is the
   bipolar provenance and agrees on every documented point.
2. **Oracle** (`scripts/generate_oracle.py`): a Python model of the
   four-register file with the instruction decode (4-level push /
   B-load / A-load / hold, with the variant switch for the
   move-vs-overwrite difference), the Table 2 output mux, and OE
   gating. `--check-table` pins every instruction row from Table 1
   (including the '9520-move/'9521-overwrite divergence), the Table 2
   mux codes, OE gating, and hold across a falling edge. Random rows
   are verified against an independent integer shadow.
3. **RTL** (`src/amd_am29520.sv`): one module with the
   VARIANT_9521 parameter (the sibling instantiates the same
   structure), the instruction-decoded register commits, the Table 2
   mux, and the pad-split Y port.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed instruction/mux/OE rows, a 4-level push stack sequence,
   and seeded random rows); formal bmc/prove/cover (structural shadow
   with an initial-state alignment assume); yosys `check -assert`
   synthesis.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #184, project fields.
