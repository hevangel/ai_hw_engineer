# Intel 8085 Verification Report

## Summary

The Intel 8085 (`intel_8085` core + native 40-pin multiplexed-bus `intel_8085_chip`) passed Verilator lint, SymbiYosys formal proofs/covers, directed 8085 feature & multiplexed bus checks, three pinned historical CP/M CPU tests on native pins (including **33,971,494** instructions of `CPUTEST.COM`), and Yosys generic synthesis with zero inferred latches.

## Verification Results

| Gate | Command / Suite | Result |
| --- | --- | --- |
| Verilator lint | `scripts/run_lint.sh` (`verilator --lint-only -Wall`) | PASS (`intel_8085` and `intel_8085_chip`) |
| Formal (SBY) | `scripts/run_formal.sh` (`intel_8085.sby`, `intel_8085_chip.sby`) | PASS (`DONE (PASS, rc=0)` across `bmc`, `prove`, and `cover`) |
| Native 8085 features | `scripts/run_software.sh` (`--features`) | PASS (`RIM`, `SIM`, `SID`/`SOD`, `TRAP` edge+level+no-retrigger, `RST 7.5` edge-latch+`R7.5`, `RST 6.5`, `RST 5.5`, fixed priority, `READY` waits, `HOLD`/`HLDA` tri-state) |
| `TST8080.COM` (SHA-256 verified) | `scripts/run_software.sh` (`--cpm`) | PASS: **654** instructions (`CPU IS OPERATIONAL`) on native 8085 pins |
| `8080PRE.COM` (SHA-256 verified) | `scripts/run_software.sh` (`--cpm`) | PASS: **1,063** instructions (`8080 Preliminary tests complete`) on native 8085 pins |
| `CPUTEST.COM` (SHA-256 verified) | `scripts/run_software.sh` (`--cpm`) | PASS: **33,971,494** instructions (`CPU TESTS OK`) on native 8085 pins |
| Yosys synthesis | `scripts/run_synth.sh` (`proc; opt; memory; opt; check -assert`) | PASS: **0 `$dlatch`** (102 local wires, 40 ports, 62 cells) |

## Bugs Caught & Fixed During Verification

- **`core_rdata` timing in `intel_8085_chip.sv`:** Replaced registered `core_rdata <= ad_i` with combinational `assign core_rdata = ad_i;` so the core samples current bus read data on the `T3` edge.
- **CP/M BDOS vector in `tb_8085_native.cpp`:** Placed `JMP F000h` at `0005h` (instead of inline `OUT 01h; RET`) so `CPUTEST.COM` reads a valid top-of-RAM stack pointer from `0006h-0007h`.

## Known Limitations

- Undocumented 8085-only opcodes (`DSUB`, `ARHL`, `RDEL`, `LDHI`, `LDSI`, `RSTV`, `SHLX`, `JNK`, `LHLX`, `JK`) and undocumented `X5`/`V` flags remain out of scope (`spec/spec.md` assumption `A2`).
- Analog/electrical timing and physical silicon validation are outside the synchronous digital RTL contract (`A3`, `A6`).
- GitHub Project metadata / cross-repo transfer for `hevangel/ai_engineer#476` is blocked by integration token scope.
