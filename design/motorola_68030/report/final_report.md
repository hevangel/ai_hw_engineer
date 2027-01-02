# Final Design Report — Motorola MC68030

## 1. Executive Summary

The Motorola MC68030 architectural core (`src/motorola_68030.sv`) extends
the MC68020 core (PR #734) with the on-chip PMMU registers (`TC`, `SRP`,
`CRP`, `TT0`, `TT1`, `MMUSR`), privileged `PMOVE` and `PFLUSHA`
instructions in Line-F space (`0xf000..0xf03f`), and MC68030 `CACR`
data-cache control bits.

- **Directed Verilator testbench** (`tb/tb_m68030.cpp`): **11 / 11 PASS**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check -top motorola_68030; check`): **PASS**

## 2. Verified MC68030 features

| # | Test | Result |
|---:|---|---|
| 1 | `PMOVE` write/read `TC` (32-bit) | PASS |
| 2 | `PMOVE` write/read `SRP` (64-bit big-endian) | PASS |
| 3 | `PMOVE` write/read `CRP` (64-bit big-endian) | PASS |
| 4 | `PMOVE` write/read `TT0` and `TT1` (32-bit) | PASS |
| 5 | `PMOVE` write/read `MMUSR` (16-bit) | PASS |
| 6 | `PFLUSHA` increments ATC flush counter | PASS |
| 7 | `PMOVE` user mode → Privilege Violation (vec 8) via `VBR` | PASS |
| 8 | `PFLUSHA` user mode → Privilege Violation (vec 8) via `VBR` | PASS |
| 9 | Non-PMMU Line-F (`0xf200`) → Line-F trap (vec 11) via `VBR` | PASS |
| 10 | `MOVEC CACR` retains MC68030 data-cache control bits | PASS |
| 11 | MC68020 compat: scaled index (`*8`) + `MULU.L` 32×32→64 | PASS |

## 3. Reproduction

```sh
sh design/motorola_68030/scripts/run_all.sh
```

## 4. Open items

- Multi-level page-table walks (`PTEST`/`PLOAD` and ATC miss refills) are
  scoped out of this initial increment.
- Separate instruction/data caches are architecturally transparent on the
  functional transaction bus.
- Yosys 0.33 full `proc`/`synth` remains open pending splitting the
  single `always_ff` ALU helpers into combinational submodules.
- Formal properties (`formal/`) and a real historical software regression
  remain open before final sign-off.
