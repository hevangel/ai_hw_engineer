# Am29521 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29521/`. The Am29520 move variant is the
sibling member (shared datapath contract, separate verification
suite).

1. **Contract**: the HSP9520/9521 datasheet (Harris, Feb 1994) — the
   Am29C517-style '9521 column of Table 1 (first-level overwrite on
   I=1/I=2) is this variant's architecture; the AMD 1986 one-pager
   chapter is the bipolar provenance. Datapath identical to the
   Am29520 sibling.
2. **Oracle** (`scripts/generate_oracle.py`): the single-model with
   the variant default flipped to '9521 — the instruction decode
   (4-level push / B-overwrite / A-overwrite / hold), the Table 2
   output mux, and OE gating. `--check-table` pins every instruction
   row (including the '9521 overwrite-vs-'9520-move divergence), the
   mux codes, OE gating, and hold. Random rows are verified against an
   independent integer shadow.
3. **RTL** (`src/amd_am29521.sv`): one module with the VARIANT_9521
   parameter defaulting to 1 (the overwrite behavior), the
   instruction-decoded register commits, the Table 2 mux, and the
   pad-split Y port.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed instruction/mux/OE rows and seeded random rows); formal
   bmc/prove/cover (structural shadow with an initial-state alignment
   assume, the overwrite cover asserting the divergence from the
   sibling's move); yosys `check -assert` synthesis.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #185, project fields.
