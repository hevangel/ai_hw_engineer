# Specification: AMD Am29050 — 3-Bus RISC Microprocessor with Integrated FPU

**Status: derived.** Member delta against the [Am29000 specification](../../am29000/spec/spec.md),
derived from *Am29050 Data Sheet* (Pub. # `15039` Rev. B, December 1994) and
*Evaluating and Programming the 29K RISC Family* (1995).

## 1. Device Identity and Delta vs Am29000

- **First documented**: `1991*` (*Am29050 User's Manual*, 1991, cited in `29kprog` Section 1.4; primary datasheet Pub. # `15039` Rev. B, December 1994; exact launch month unestablished).
- **Package / Speed**: 169-lead PGA (141 signal pins), pin- and bus-compatible with Am29000; 20/25/33/40 MHz (up to 55 MIPS sustained, 80 MFLOPS peak).
- **`CFG.PRL`**: `8'h20` (Processor number 1 in bits `[7:5]`, Revision 0).
- **Integrated IEEE-754 FPU (`src/amd_am29050_fpu.sv`)**: Directly executes single- and double-precision `FADD`/`DADD`, `FSUB`/`DSUB`, `FMUL`/`DMUL`, `FDIV`/`DDIV`, `FDMUL`, `FEQ`/`DEQ`, `FGT`/`DGT`, `FGE`/`DGE`, `CONVERT`, `SQRT`, `CLASS`, and 4×64-bit accumulator MAC operations (`FMAC`/`DMAC`/`FMSM`/`DMSM`/`MFACC`/`MTACC`). Uses `FPE` (`sr160`) rounding/enable controls and updates sticky `FPS` (`sr162`) flags, raising Vector 22 with `EXOP` on enabled exceptions.
- **1-Kbyte Branch Target Cache (`src/amd_am29050_btc.sv`)**: 2-way × 32 lines × 4 words (twice Am29000's 512 B BTC).
- **Region Mapping Units (`RMA0`/`RMC0` = `sr16`/`sr17`, `RMA1`/`RMC1` = `sr18`/`sr19`)**: Two programmable power-of-2 region mappers evaluated in parallel with the 64-entry TLB.
- **Monitor Mode & Hardware Breakpoints**: `RSN` (`sr15`), `SPC0..2` (`sr20..22`), `IBA0`/`IBC0` (`sr23`/`sr24`), `IBA1`/`IBC1` (`sr25`/`sr26`). Synchronous traps while `CPS.DA == 1` enter Monitor Mode at ROM `0x0000_0010`.
- **Condition Code Accumulator**: `gr2` shifts in bit 31 of Boolean compare results; `gr3` reads/writes the 32-bit accumulator.

## 2. Assumption Ledger

- **ASSUMPTION-01..06**: Inherited from [Am29000 spec](../../am29000/spec/spec.md).
- **ASSUMPTION-050-FPU-01**: Subnormal inputs are flushed to signed zero and subnormal outputs underflow to signed zero (raising Underflow + Inexact).
- **ASSUMPTION-050-FPU-02**: `FDIV`/`DDIV`/`SQRT` execute iteratively (1 bit/cycle) asserting `busy_o` to keep gate count compact for synthesis and formal verification; all other FP operations complete in 1 cycle.
- **ASSUMPTION-050-EAG-PAC**: The microarchitectural 4-entry Physical Address Cache (PAC) and Early Address Generator (EAG) are transparent performance structures (non-programmer-visible per `29kprog` Section 1.4) and are not modeled separately.
