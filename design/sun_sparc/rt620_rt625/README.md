# Ross hyperSPARC (RT620 / RT625)

Member issue: [#657](https://github.com/hevangel/ai_hw_engineer/issues/657) · Parent family: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642) ([Sun SPARC family](../README.md))

## Historical context and importance

The **Ross hyperSPARC** (codename **Pinnacle**, originally Cypress Semiconductor `CY7C620`/`CY7C625`, later ROSS Technology **`RT620`/`RT625`/`RT626`** under Fujitsu) is a high-clock **SPARC V8** 32-bit RISC superscalar microprocessor chip set introduced in **1993** (shipping November 1993 at 55 and 66 MHz, later scaling to 90–200 MHz) for Sun **SPARCstation 10** and **SPARCstation 20** MBus modules. Unlike the single-die SuperSPARC, hyperSPARC partitioned the processor onto a multi-chip ceramic PGA module (MCM) with:
- **RT620 CPU**: 2-way superscalar SPARC V8 integer + floating-point processor (~1.2–1.5M transistors, 0.65 µm 2-layer metal CMOS on initial silicon), 8 KB on-die instruction cache, 136 integer registers (`NWINDOWS = 8`), and the hyperSPARC-specific **`%iccr` (`%asr31`)** register controlling instruction cache enable (`ICE`) and `FLUSH` trap disable (`FTD`).
- **RT625 / RT626 CMTU**: Cache Controller, Memory Management, and Tag Unit (~800k transistors) implementing the 36-bit SRMMU (`MCR[31:24] = 8'h17`), 65,536 contexts, Boot Mode (`MCR.BM`), asynchronous fault registers (`AFSR`/`AFAR`), MBus Module ID (`MCR.MID`), and direct-mapped L2 cache control paired with four **RT627** or four/eight **RT628** Cache Data Units (256 KB / 512 KB / 1 MB).

### Introduction year

- **1993** (shipping November 1993 at 55/66 MHz; earlier Hot Chips IV / Cypress announcement 1992) — ([Wikipedia: hyperSPARC](https://en.wikipedia.org/wiki/HyperSPARC), *Microprocessor Report* Nov. 15, 1993, Ross Technology `hyper.pdf` whitepaper).

### Hardware distinctions (historical chip set vs. this M1 RTL model)

| Property | Historical Ross hyperSPARC (RT620 / RT625) | Source |
| --- | --- | --- |
| Architecture | SPARC V8 (32-bit big-endian, 2-way superscalar, 4/5-stage pipeline, HW `UMUL`/`SMUL`/`UDIV`/`SDIV`, `STBAR`, `FLUSH`) | SPARC V8 Manual (1992); Ross `hyper.pdf` |
| `PSR.impl` / `PSR.ver` | `4'h1` (Cypress/ROSS) / `4'hF` (`RT620`; `4'hE` for `RT625`/`RT626` rev variant) | Linux `ross.h`, `cpu.c`; NetBSD `cpu.c` |
| Register windows (`NWINDOWS`) | **8** (8 globals + 8×16 windowed = 136 32-bit registers) | Wikipedia; Ross `hyper.pdf` |
| `%iccr` (`%asr31`) | `ICE` (bit 0: I-cache enable), `FTD` (bit 1: when `0`, `FLUSH` raises `unimplemented_flush` `tt = 0x25`) | Linux `ross.h`; NetBSD `cpu.c` & `ctlreg.h` |
| FPU | On-chip combined IU/FPU (`FSR.ver = 0`) | Linux `cpu.c` |
| CMTU SRMMU (`RT625`/`RT626`) | `MCR[31:24] = 8'h17`, **36-bit PA**, **65,536 contexts** (`CTXR` mask `0xFFFF`), `CTPR` mask `0xFFFFFFC0`, `MCR.BM` (bit 14), `MCR.MID` (bits `18:15`), `AFSR`/`AFAR` (`0x500`/`0x600`, diag `0x1500`/`0x1600`) | Linux `ross.h`; NetBSD `cpu.c` & `ctlreg.h` |
| On-die / L2 caches | 8 KB on-die I-cache (`ASI 0x31` flash clear); external 256 KB / 512 KB / 1 MB L2 via RT627/RT628 CDUs | Ross `hyper.pdf`; Linux `ross.h`; NetBSD `ctlreg.h` |
| Clock / process / transistors | 55–66 MHz initial (later 90–200 MHz), 0.65 µm 2-layer metal CMOS initial, ~1.2–1.5M transistors (RT620) + ~800k (RT625) | Wikipedia; Ross `hyper.pdf`; Hot Chips IV |
| Package | Multi-chip ceramic PGA module (MCM) for MBus (Level 1/2) | Ross `hyper.pdf`; Wikipedia |

This M1 architectural RTL model implements:
- Full **SPARC V8 Integer Unit** with `NWINDOWS = 8` (136 regs), `PSR.impl = 4'h1`, `PSR.ver = 4'hF` (parameterizable `PSR_VER`), iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV` with V8 clamping and `TT_DIV_ZERO = 8'h2A`, **`%iccr` (`%asr31`)** with `FTD`/`ICE` where `FLUSH` traps with `TT_UNIMP_FLUSH = 8'h25` when `FTD == 0` (matching Linux `ross.h`), and SPARC V7/V8 traps and interrupts.
- **RT625/RT626 CMTU SRMMU** with **full 36-bit physical bus (`bus_addr[35:0]`)**: `MCR[31:24] = 8'h17` (parameterizable `MBUS_MID` and `BOOT_MODE_RESET`), `CTPR` mask `0xFFFFFFC0`, `CTXR` mask `0x0000FFFF`, `SFSR`/`SFAR` (`0x300`/`0x400`, diag `0x1300`/`0x1400`), **`AFSR`/`AFAR`** (`0x500`/`0x600` with `AFSR` clear-on-read, diag `0x1500`/`0x1600`), `TRCR` (`0x1000`), Boot Mode (`MCR.BM` bit 14 routes I-fetches to `0xF_F000_0000 | pc[27:0]`), 36-bit bypass (`ASI 0x20`–`0x2F`), 3-level Context→L1→L2→L3 walk for 16 MB/256 KB/4 KB pages, `ASI 0x03` Flush/Probe, Table H-6 permissions, `R`/`M` writeback, `MCR.NF` data no-fault mode, and **`ASI 0x31`** (`ASI_HICACHECLR` whole I-cache flash clear stub).

### Out of scope (explicit limits)
- **No silicon-equivalence claim**: single-issue multi-cycle synchronous bus FSM does not model the 2-way superscalar pipeline timing, 18/37-cycle hardware mul/div latencies, store/write buffer latency, 0.65 µm CMOS electrical characteristics, or MCM package pinout/power.
- **On-chip FPU (`FSR.ver = 0`) omitted**: FP instructions raise `fp_disabled` (`tt = 8'h04`).
- **Caches, TLB, and RT627/RT628 CDUs omitted**: 8 KB I-cache and external L2 cache arrays/tags are not modeled; `MCR.CE`/`CM`/`MR`/`CS`/`C`/`WBE`/`SE`/`CWR` and `ICCR.ICE` are stored bits, and `ASI 0x31` / `ASI 0x03` flush complete as architectural stubs.
- **`AFSR`/`AFAR` are register-only in M1**: synchronous bus errors raise `TT_INST_ACCESS_EX`/`TT_DATA_ACCESS_EX`; `AFSR`/`AFAR` support clear-on-read (`0x500`) and diagnostic RW (`0x1500`/`0x1600`) without asynchronous MBus write-error injection.
- **No MBus Level 1/2 electrical arbitration, SMP coherency, or OpenBoot ROM / SPARCstation 10/20 system integration**.

## Sources

- SPARC International, *The SPARC Architecture Manual, Version 8* (1992) — [LSU PDF](https://www.ece.lsu.edu/ee4720/sam.pdf), [swtch PDF](https://research.swtch.com/sparcv8.pdf)
- Ross Technology, *hyperSPARC: The Next-Generation SPARC* (`hyper.pdf`) — [Bitsavers mirror](http://ftpmirror.your.org/pub/misc/bitsavers/components/rossTechnology/Ross_SPARC/hyper.pdf)
- Ross Technology, *hyperSPARC Modules*, Hot Chips IV (1992) — [PDF](https://old.hotchips.org/wp-content/uploads/hc_archives/hc04/3_Tue/HC4.S8/HC4.8.1.pdf)
- Linux kernel: `arch/sparc/include/asm/ross.h`, `arch/sparc/kernel/cpu.c`
- NetBSD kernel: `sys/arch/sparc/sparc/cpu.c` (`module_hypersparc`, `cpumatch_hypersparc`), `sys/arch/sparc/include/ctlreg.h` (`ASI_HICACHECLR`, `SRMMU_AFSR`/`AFAR`, `HYPERSPARC_PCR_*`, `HYPERSPARC_ASRNUM_ICCR`)
- [Wikipedia: hyperSPARC](https://en.wikipedia.org/wiki/HyperSPARC)

## Documents

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)
