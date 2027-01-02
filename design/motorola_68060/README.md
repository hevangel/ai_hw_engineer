# Motorola MC68060

## Historical Context
The **Motorola MC68060** (introduced **1994**; exact announcement/shipment month varies by source and is not guessed) is the final and highest-performing CPU in the Motorola 68000 (68k) family. It introduced a superscalar in-order dual-issue integer pipeline, branch cache, enlarged split instruction/data caches, the `PCR` (Processor Configuration Register) and `BUSCR` (Bus Control Register), `LPSTOP` low-power stop, and `PLPAR`/`PLPAW` physical address load instructions, while removing `MSP`, `ISP`, and `MMUSR` from `MOVEC` and trapping certain legacy instructions for software emulation via M68060SP.

## Status
- Verilator lint: **PASS**
- Directed Verilator C++ testbench (`tb/tb_m68060.cpp`): **10 / 10 passed**
- Yosys 0.33 `hierarchy -check -top motorola_68060; check`: **PASS**

## Implemented Scope
- Derived from `design/motorola_68040/src/motorola_68040.sv` (`motorola_68060` top module).
- `MOVEC`: added `BUSCR` (`0x008`) and `PCR` (`0x808`, reset `0x04300100`, read-only `[31:8]`, writable `[7:0] & 8'h83`); removed `CAAR` (`0x802`), `MSP` (`0x803`), `ISP` (`0x804`), and `MMUSR` (`0x805`) → Illegal Instruction (vector 4).
- Privileged `PLPAR (An)` (`0xf5c8..0xf5cf`) and `PLPAW (An)` (`0xf588..0xf58f`) with identity translation (`plpa_cnt`) and user-mode Privilege Violation (vector 8).
- Privileged `LPSTOP #imm16` (`0xf800 0x01c0 imm16`): updates `SR` with `M` bit forced to `0`, latches `lpstop_q`, traps user mode (vector 8) and invalid extension words (vector 4).
- Retained MC68040 `CINV*`/`CPUSH*`, `PFLUSH*`, and `MOVE16`.
- Unimplemented FPU Line-F (`0xf200..0xf3ff`) traps to vector 11.

## Reproducing
```sh
./design/motorola_68060/scripts/run_all.sh
```

## Documents
- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Final report](report/final_report.md)
