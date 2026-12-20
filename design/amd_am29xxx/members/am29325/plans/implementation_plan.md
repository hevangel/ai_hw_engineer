# Am29325 implementation plan

Branch `design/add-am29325`, member folder
`design/amd_am29xxx/members/am29325/`.

1. **Oracle model first** (`scripts/generate_oracle.py`): a Python model
   of the full chip — ALU (8 operations, IEEE/DEC formats, four rounding
   modes with exact rational arithmetic), six-flag generator, register
   datapath (R/S/F with enables and feedthrough, I3/I4 muxes), and the
   three I/O modes with half-cycle holding registers. The
   `--check-table` guard pins the manual's worked examples (NAN examples
   1-3, DEC-reserved examples 1-2, the format examples 3.5/−11.375 in
   both formats via DEC↔IEEE conversions, the 2 MINUS S zero-sign rule,
   FP-TO-INT rounding examples from Figures 10/12/14/16).
2. **Independent arithmetic assertions**: R PLUS S/MINUS/TIMES results are
   cross-checked against exact Fraction arithmetic rounded by an
   independent single-precision packer; INT-TO-FP/FP-TO-INT against
   Python integer/float conversions; conversions against structural
   field remapping. The model must agree with these before any RTL.
3. **RTL** (`src/amd_am29325.sv`): one module; ALU + rounding + exception
   stages; register datapath with I/O modes; `ifdef FORMAL` observation
   ports. F bus as the `f_o/f_oe_o` pad-split; flags on `flag_o`.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation over
   generated vectors (worked examples, directed exceptions, rounding-mode
   sweeps, I/O-mode sequences, random operand sweeps with independent
   checks); SymbiYosys bmc/prove/cover; yosys `check -assert`.
5. **Reports/tracking**: `report/final_report.md`, family README row,
   design index, evidence on #169, project fields.
