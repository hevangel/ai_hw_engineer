# Intel 8085

**First introduced: 1976** (Intel *MCS-80/85 Family User's Manual*, Order No. `9800301E`; *8085A/8085AH Data Sheet*, Order No. `231718-002`).

8-bit NMOS microprocessor extending the Intel 8080 with a single +5V supply, on-chip clock generator (`X1/X2` ÷ 2 → `CLK OUT`), multiplexed address/data bus (`AD7:0` + `A15:8` with `ALE`, `IO/M#`, `S1:S0`), serial I/O (`SID`/`SOD`), `RIM`/`SIM` instructions, and expanded interrupts (`TRAP`, `RST 7.5`, `RST 6.5`, `RST 5.5`, `INTR`).

## Why It Is Important

The Intel 8085 powered the Intel SDK-85 trainer, TRS-80 Model 100, NEC PC-8201, Kyocera Kyotronic 85, Olivetti M10, and NASA's Mars Pathfinder Sojourner rover.

## Architecture

- [`src/intel_8085_alu.sv`](src/intel_8085_alu.sv) — 8-bit ALU matching 8080/8085 flag semantics.
- [`src/intel_8085.sv`](src/intel_8085.sv) — Core execution engine with `RIM`/`SIM`, `SID`/`SOD`, `TRAP`, `RST 7.5/6.5/5.5`, and `INTR`.
- [`src/intel_8085_chip.sv`](src/intel_8085_chip.sv) — Native multiplexed-bus digital chip wrapper (`CLK OUT = X1 / 2`, `ALE`, `AD7:0`, `A15:8`, `RD#`/`WR#`/`IO/M#`/`S1:0`/`INTA#`, `HOLD`/`HLDA`, `READY`).

## Documents

- Specification & assumption ledger: [spec/spec.md](spec/spec.md)
- Implementation plan: [plans/implementation_plan.md](plans/implementation_plan.md)
- Verification report: [report/final_report.md](report/final_report.md)

## Verification

```sh
sh design/intel_8085/scripts/run_all.sh
```

Individual entry points: `run_lint.sh`, `run_formal.sh`, `run_software.sh`, `run_synth.sh`.

## Primary Sources

1. Intel *MCS-80/85 Family User's Manual*, Order No. `9800301E`.
2. Intel *8085A/8085AH Data Sheet*, Order No. `231718-002`.
