# Am29C334 testplan

1. **Oracle self-check (`--check-table`)**:
   - Verify non-pipelined flow-through, A-A/A-B transparency, byte merge, and latch hold.
   - Verify pipelined read-modify-write sequence (`2-84` text scenarios): immediate `A->A`, `B->B`, `B->A`, `A->B` forwarding on full word, low-byte-only, and high-byte-only writes, plus subsequent non-forwarded RAM readback, `LEA`/`LEB` immunity in `PIPE=0`, and staggered `CLKA` / `CLKB` transfers.
2. **Lockstep Verilator simulation (`scripts/run_sim.sh`)**:
   - Phase 1 (`PIPE = 1`): prefill 64×18 array + ~27,000 directed & seeded random non-pipelined drives (`Am29334`-compatible backward check).
   - Phase 2 (`PIPE = 0`): initialize all 64×18 entries synchronously via pipelined `CLKA` writes; exercise every directed forwarding class (`A->A`, `B->A`, `B->B`, `A->B`, low/high/both bytes, mixed dual-port low+high forwarding to same word, non-matching address no-forward, `WEH=WEL=1` no-write, `LEA/LEB=0` immunity, `OEA/OEB` three-state), staggered independent `CLKA`/`CLKB` clocks (`CLKA`-only writes then `CLKB` reads and vice-versa), plus 12,000 seeded random pipelined cycles with readback checks.
3. **Formal verification (`scripts/run_formal.sh`)**:
   - SymbiYosys `smtbmc z3` (`clk2fflogic` for multi-clock/latch domains):
     - `bmc` depth 12: combinational output enables, `PIPE=1` mux/latch transparency, `PIPE=0` per-byte forwarding mux assertions, and `anyconst` watched-cell shadow invariants in both `PIPE=1` (`always_latch` array) and `PIPE=0` (separate `CLKA`/`CLKB` synchronous LVT arrays).
     - `prove` k-induction (with `fml_clk_i` assumption cleanly aligning clocks or documenting `clk2fflogic` induction boundary if cross-clock `clk2fflogic` requires clock assumptions — check actual result).
     - `cover`: reachability across byte enables, `PIPE=1` transparency/hold, `PIPE=0` all 4 forwarding directions (`A->A`, `B->A`, `B->B`, `A->B`) in both bytes, independent `CLKA`/`CLKB`, and OE states.
4. **Lint & Synthesis**:
   - `verilator --lint-only -Wall --top-module amd_am29c334` (0 errors, 0 warnings).
   - `yosys synth -top amd_am29c334; check -assert` (0 errors).
