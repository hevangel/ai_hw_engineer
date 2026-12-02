# Am29027 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29027/`.

1. **Contract**: the Am29027 datasheet (Pub# 09114 Rev. C, Oct 1989)
   in the 1990 29K Family Data Book; tables verified against page
   renders (see `../spec/spec.md` and `../references/README.md`).
2. **Oracle first** (`scripts/generate_oracle.py`): a Python
   transaction-level model of the accelerator:
   - the 13 transaction requests with the DREQT0 /
     operation-in-progress behaviors and status responses
     (CDA/DRDY/DERR/EXCP);
   - the register set (R/S/R-Temp/S-Temp/F/I/I-Temp, RF0-RF7 with
     precision bits, mode/status/flag/precision registers);
   - the 28 base operations over the nine data formats with the six
     rounding modes, IEEE mode bits (SU/TRP/SAT/AP), IBM mode bits
     (BU/BS), sign-change blocks, operand muxes and constants;
   - flow-through and pipeline operation sequencing including delayed
     reads, halt-on-error, save-state ordering and pipeline
     invalidation.
   `--check-table` pins the formats, rounding modes, sign-change
   blocks, constants, flag placement (Table 11) and directed
   operation rows (Table 9) against exact Python arithmetic before
   any random vectors are generated.
3. **RTL** (`src/amd_am29027.sv`): one module; transaction control
   unit, register file, operand muxes, format-convert blocks feeding a
   64-bit ALU (IEEE/DEC/IBM add/mul/compare paths implemented as
   exact rational-arithmetic datapaths: align, normalize, round per
   RMS), flag assembly, status update, output mux, three-state F bus
   with pad-split convention.
4. **Verification gates**: Verilator `-Wall` lint; lockstep
   simulation where the C++ driver replays generated transaction
   streams (directed operation/transaction coverage + seeded random
   transaction streams) and compares CDA/DRDY/DERR/EXCP, F-bus words
   and final state; formal bmc/prove/cover with a structural shadow
   of the control-unit and register-file state; yosys `check -assert`
   synthesis.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #159, project fields.
