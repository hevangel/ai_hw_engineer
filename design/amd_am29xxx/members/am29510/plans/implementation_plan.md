# Am29510 implementation plan

Branch `design/add-am29325` (series worktree branch), member folder
`design/amd_am29xxx/members/am29510/`.

1. **Contract**: the Am29510's own datasheet is a one-page PRELIMINARY
   chapter (1986 handbook, page 131); the detailed contract (Table 1
   preload truth table, format tables) comes from the LMA1010/2010
   datasheet (Logic Devices) — a functional replacement for the
   Am29510 per its manufacturer. The one-pager prose agrees on the
   architecture (16 × 16, 35-bit accumulator, TC/RND control register
   clocked whenever either input register is clocked, ACC/SUB/ADD/PREL
   control, independent clocks, P-port preload).
2. **Oracle first** (`scripts/generate_oracle.py`): a Python model of
   the MAC — X/Y input registers with the CLKX|CLKY OR-gated control
   register (TC, RND, ACC, SUB/ADD), the exact per-mode 32-bit
   multiply sign/zero-extended to 35 bits, RND adding 2^15, the 35-bit
   accumulator with LOAD/ADD/SUBTRACT/PRELOAD (LMA1010 Table 1), and
   the three bidirectional P ports with the dual-function LEx/OEx
   pins. `--check-table` pins the multiply modes, rounding, all four
   accumulator functions, the preload matrix, and the OR-gate
   control-register capture. Random rows are verified against exact
   Python integer arithmetic (pre-edge and post-edge views).
3. **RTL** (`src/amd_am29510.sv`): one module; the registers, the
   multiply/round path, the 35-bit accumulator add/sub, the
   dual-function LE/OE pin logic, and the three pad-split ports with
   `ifdef FORMAL` observation.
4. **Verification gate**: Verilator `-Wall` lint; lockstep simulation
   (directed mode/rounding/accumulate/preload rows + seeded random
   rows); formal bmc/prove/cover (structural shadow with the same
   clock-to-D structure, initial-state alignment assume); yosys
   `check -assert` synthesis with `-noabc`.
5. **Reports/tracking**: `report/final_report.md`, member README,
   family README row, design index, evidence on #183, project fields.
