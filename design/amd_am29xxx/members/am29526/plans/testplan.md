# Am29526–Am29529 Verification Plan

1. **Transcription Guard (`generate_oracle.py --check-table`)**
   - Independently recomputes Q15 `-sin` and `-cos` via Python `math.sin`/`math.cos`, verifies all datasheet sample points (`0, 512, 1024, 1536, 2047`), half-wave symmetry, and 3-pin OE gate logic (`~e1_n & e2 & e3`).
2. **Exhaustive Lockstep Simulation (`run_sim.sh`)**
   - Sweeps ALL `2,048 × 8 = 16,384` combinations of `(a_i[10:0], e1_n_i, e2_i, e3_i)` in Verilator against the Python reference table.
3. **Formal Verification (`run_formal.sh`)**
   - Combinational `bmc`, `prove` (exhaustive SMT across all 2,048 inputs + 8 enable states), and `cover` asserting `f_oe_o`, all 5 datasheet landmark bytes, and full-table MS-byte Q15 sign invariants.
4. **Synthesis (`run_synth.sh`)**
   - Synthesizes combinational ROM cleanly in Yosys with `check -assert` (`0` flip-flops).
