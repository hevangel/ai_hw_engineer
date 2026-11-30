# Implementation plan: Am29337

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29337/`.

1. **Contract from the rendered pages**: the 1988 data book's Am29337
   chapter (Publication # 08546 Rev B, June 1987; PDF pages 230-241)
   is OCR-garbled in Tables 1/2, so the tables, the block diagram and
   the WF023040 loading waveform are transcribed from 200-dpi renders
   (`work/am29xxx_refs/b37p*.png`). The render verification corrected
   an earlier draft's two misreadings (CO_L operand order; ENL/ENU
   polarity) — see the spec ledger and the final report.
2. **Oracle first** (`scripts/generate_oracle.py`): a Python model of
   the slice (limit registers with active-HIGH enables; the Table 1
   carry semantics CO_L = CI_L ? L≤D : L<D and CO_U = CI_U ? D≤U :
   D<U; OOB = ¬(CO_L·CO_U); signed/unsigned comparison selection).
   `--check-table` pins every Table 1 row, all sixteen Table 2 region
   rows in both compare modes, the ENL/ENU load/hold behavior, and the
   Figure 1 two-slice 32-bit cascade against true 32-bit comparisons.
3. **RTL** (`src/amd_am29337.sv`): one module; two limit registers,
   the comparators with the signed mux, the carry relaxation and the
   OOB NAND; `ifdef FORMAL` observation ports.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (31k directed + seeded-random rows: region sweeps around loaded
   windows in both modes, all CI combinations, EN behavior); formal
   bmc/prove/cover (commit contract via $past, comb contracts vs
   recomputed comparisons); yosys `check -assert`.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #173, project fields.
