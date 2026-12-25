# MicroVAX 78032 Formal Verification Plan

- **Engine:** SymbiYosys (`sby`) with SMT solvers inside `hevangel/ai-hw-engineer:latest`.
- **Config:** `formal/dec_78032.sby` with `[tasks]` for `bmc`, `prove` (combinational/inductive sub-blocks), and `cover`.
- **Properties:**
  1. `formal/dec_78032_mmu_props.sv`: `S1` (`va[31:30]==2'b11`) always length-violates when `MAPEN=1`; User mode never passes Kernel-only PTE protection (`prot=1..4`); `TBIA` clears all 8 TB valid bits next cycle; `MAPEN=0` bypasses translation with identity PA. Non-vacuity covers for TB hit, TB miss, Kernel read OK, User ACV, and TNV.
  2. `formal/dec_78032_alu_props.sv`: `ADDL`/`SUBL` exact 32-bit wrap, signed overflow `V`, unsigned carry/borrow `C`, `Z`/`N`; logical/move ops preserve `C` and clear `V`. Non-vacuity covers for overflow, carry/borrow, zero, negative.
  3. `formal/dec_78032_ifetch_props.sv`: 8-byte FIFO preserves exact byte ordering across stalls and clears cleanly on `flush`. Non-vacuity covers for full 8-byte fill, unaligned 4-byte pop, and flush recovery.
