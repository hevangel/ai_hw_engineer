# Final Design Report — Motorola MC68020

## 1. Executive Summary

The Motorola MC68020 architectural core (`src/motorola_68020.sv`) extends
the MC68010 core (PR #732) with a full 32-bit address bus, `SR.M` /
`MSP` / `ISP` / `USP` banking, `CACR`/`CAAR`/`MSP`/`ISP` in `MOVEC`,
scaled brief-extension indexing, `Bcc.L`/`BRA.L`/`BSR.L`, `EXTB.L`,
`LINK.L`, and 32/64-bit `MULU.L`/`MULS.L`/`DIVU.L`/`DIVS.L`.

- **Directed Verilator testbench** (`tb/tb_m68020.cpp`): **12 / 12 PASS**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check -top motorola_68020; check`): **PASS**

## 2. Verified MC68020 features

| # | Test | Result |
|---:|---|---|
| 1 | `MOVEC` write/read `CACR`, `CAAR`, `MSP`, `ISP` | PASS |
| 2 | `SR.M=1` banks `A7` to `MSP` without touching `ISP` | PASS |
| 3 | Scaled index (`*8`) + full 32-bit address bus access (`0x1200302c`) | PASS |
| 4 | `BRA.L` and `BSR.L` 32-bit displacements | PASS |
| 5 | `EXTB.L` negative and positive sign-extension | PASS |
| 6 | `LINK.L #-256` and `UNLK` round-trip | PASS |
| 7 | `MULU.L` 32×32 → 64-bit `Dh:Dl` | PASS |
| 8 | `MULS.L` 32×32 → 32-bit overflow sets `V` | PASS |
| 9 | `DIVU.L` 64/32 → `Dq`, `Dr` | PASS |
| 10 | `DIVS.L` 32/32 signed quotient and remainder | PASS |
| 11 | `DIVS.L` divide-by-zero traps to vector 5 via `VBR` | PASS |
| 12 | MC68010 compat: `RTD #-4` | PASS |

## 3. Reproduction

```sh
sh design/motorola_68020/scripts/run_all.sh
```

## 4. Open items

- Full-format / memory-indirect extension words (`ext[8]=1`), bit-field
  instructions (`BF*`), `CALLM`/`RTM`, `CAS`/`CAS2`, `CHK2`/`CMP2`, and
  coprocessor (`cp*`) instructions are scoped out of this increment.
- The 256-byte instruction cache is architecturally transparent on the
  functional transaction bus.
- Yosys 0.33 full `proc`/`synth` remains open pending splitting the
  single `always_ff` ALU helpers into combinational submodules.
- Formal properties (`formal/`) and a real historical software regression
  remain open before final sign-off.
