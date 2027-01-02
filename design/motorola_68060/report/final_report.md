# Motorola MC68060 Verification Report

## Summary
- **RTL:** `design/motorola_68060/src/motorola_68060.sv`
- **Testbench:** `design/motorola_68060/tb/tb_m68060.cpp`
- **Script:** `design/motorola_68060/scripts/run_all.sh`

## Results
- `verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME`: **PASS** (`=== LINT OK ===`)
- Directed Verilator C++ testbench (`Vmotorola_68060`): **10 / 10 passed**
  1. `MOVEC PCR read default 0x04300100 and write mask 0x83` — PASS
  2. `MOVEC write/read BUSCR (0x008)` — PASS
  3. `MOVEC removed CAAR/MSP/ISP/MMUSR -> Illegal Instruction (vec 4)` — PASS
  4. `PLPAR/PLPAW increment counter and keep identity PA` — PASS
  5. `PLPAR user mode -> Privilege Violation (vec 8) via VBR` — PASS
  6. `LPSTOP #$3300 latches lpstop_q and loads SR=0x2300 (M=0)` — PASS
  7. `LPSTOP user mode -> Privilege Violation (vec 8) via VBR` — PASS
  8. `LPSTOP bad extension word -> Illegal Instruction (vec 4)` — PASS
  9. `MC68040 compat: CPUSHA BC, PFLUSHA, MOVE16 (A0)+,(A1)+` — PASS
  10. `FPU Line-F (0xf200) -> Line-F trap (vec 11) via VBR` — PASS
- Yosys 0.33 (`read_verilog -sv ...; hierarchy -check -top motorola_68060; check`): **PASS** (`=== YOSYS HIERARCHY+CHECK OK ===`)

## Known Limitations
- No FPU execution unit (`0xf200..0xf3ff` traps to vector 11).
- No hardware page-table walk / ATC refill (`PLPAR`/`PLPAW` perform identity translation).
- No superscalar dual-issue pipeline, branch cache, or M68060SP unimplemented-integer trapping.
- No `.sby` formal properties or real historical software regressions yet.
- Full Yosys 0.33 `synth` stalls in `proc_prune` on the single large `always_ff` block (same constraint as MC68000–MC68040); `hierarchy -check` + `check` passes cleanly.
