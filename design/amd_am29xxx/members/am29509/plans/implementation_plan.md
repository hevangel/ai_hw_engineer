# Am29509 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29509/`.

1. **Contract**: the Am29C509 datasheet (Publication # 04986 Rev E,
   January 1988) is the functional contract of record for the bipolar
   Am29509 (fetched from bitsavers `_dataSheets/1988_29C509.pdf`; 16
   scanned pages rendered `c509p01..16.png` and the functional pages
   transcribed). The 1986 handbook's Am29509/L509 one-page chapter is
   the bipolar provenance. The family treats 29C derivatives as
   sharing the bipolar contract (am29323/am29325 precedent).
2. **Oracle first** (`scripts/generate_oracle.py`): a Python model of
   the MAC — X/Y input registers with the CLKX|CLKY OR-gated control
   register (TC, RND, ACC, SUB/ADD), the exact per-mode 24-bit
   multiply sign/zero-extended to 27 bits, RND adding 2^11, the
   27-bit accumulator with LOAD/ADD/SUBTRACT (Table 2), PREL
   preload-vs-operate mode with the dual-function LEx/OEx pins
   (Table 1: Q/Z/PL per section), CLKp-clocked accumulator registers,
   and the three bidirectional P ports with pad splits.
   `--check-table` pins the multiply modes, rounding, the four
   accumulator functions, the preload matrix, and the OR-gate
   control-register capture. Random rows are verified against exact
   Python integer arithmetic (pre-edge and post-edge views).
3. **RTL** (`src/amd_am29509.sv`): one module; the registers, the
   multiply/round path, the 27-bit accumulator add/sub, the
   dual-function LE/OE pin logic, and the three pad-split ports with
   `ifdef FORMAL` observation.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed mode/rounding/accumulate/preload rows + seeded random
   rows); formal bmc/prove/cover (structural shadow with the same
   clock-to-D structure, initial-state alignment assume); yosys
   `check -assert` synthesis with `-noabc`.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #232, project fields.
