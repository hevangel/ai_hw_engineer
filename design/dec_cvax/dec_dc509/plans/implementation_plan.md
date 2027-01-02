# DEC CVAX Clock (`DC509`) Implementation Plan

1. Single synthesizable SystemVerilog module `src/dec_dc509.sv` implementing the 4-phase divider, CMOS/MOS fanout clocks, `mcyc_sync`, and 2-FF `RESET`/`ERR`/`RDY` synchronizers with inline `` `ifdef FORMAL `` invariants.
2. Add scripts under `scripts/` (`sources.sh`, `run_lint.sh`, `run_formal.sh`, `run_sim.sh`, `run_synth.sh`, `run_all.sh`).
3. Verify lint, formal proof + cover, independent Python cycle-exact differential simulation, and Yosys synthesis.
