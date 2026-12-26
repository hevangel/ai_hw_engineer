# Intel 8048 / MCS-48 Verification Report

## Summary

The parameterized `intel_8048_core` RTL covering **8048** (1K/64B), **8049** (2K/128B), **8035** (ROM-less external program memory), and **8748** passed Verilator lint across all three configurations, SymbiYosys formal verification (`bmc` + `cover`), directed MCS-48 simulation, and Yosys generic synthesis with zero inferred latches.

## Verification Results

| Gate | Command / Suite | Result |
| --- | --- | --- |
| Verilator lint | `scripts/run_lint.sh` (8048, 8049, 8035) | PASS |
| Formal (SBY) | `scripts/run_formal.sh` (`intel_8048.sby`, `EXT_ROM=1`, `memory_map`) | PASS (`DONE (PASS, rc=0)`, 5/5 covers reached) |
| MCS-48 simulation | `scripts/run_sim.sh` (`tb/tb_8048.cpp`) | PASS (`ALU`/`DA A`/`SWAP`/`RB0-1`/`DJNZ`/`CALL`/`RET`/`MOVX`/`EA` external ROM/`INT#`/`RETR`/`TCNT` overflow) |
| Yosys synthesis | `scripts/run_synth.sh` (`EXT_ROM=1`, `check -assert`) | PASS: **0 `$dlatch`** (2,471 wires, 35 ports, 2,482 cells) |

## Bugs Caught & Fixed During Verification

- **`RRC A` bit packing** (`8'h67`) and **`MOV A, PSW`** (`8'hC7`) corrected before simulation.
- **`DA A` carry width** widened from 8 to 9 bits (`({1'b0, a} + {1'b0, da_corr}) > 9'h0FF`).
- **Formal `ram` mapping:** Added `memory_map; opt -full` in `intel_8048.sby` to eliminate false `$mem_v2` combinational loop detection on indirect `@Ri` reads.

## Known Limitations

- Single-cycle instruction retirement abstracts physical 15-state XTAL/ALE/PSEN# timing (`spec/spec.md` `A1`).
- Port expander (`MOVD`/`ORLD`/`ANLD`) and full Odyssey² VDC (8244/8245) system integration are outside this chip baseline (`A4`, `A5`).
- GitHub Project metadata / cross-repo transfer for `hevangel/ai_engineer#474` is blocked by integration token scope.
