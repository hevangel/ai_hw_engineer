# SuperSPARC (TI TMS390Z50 / Viking)

Member issue: [#654](https://github.com/hevangel/ai_hw_engineer/issues/654) · Parent family: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642) ([Sun SPARC family](../README.md))

## Historical context and importance

The **Texas Instruments TMS390Z50** (Sun parts **`STP1020NPGA`**, **`STP1020PGA`**, **`STP1020APGA`**, codename **Viking**) is a superscalar **SPARC V8** 32-bit RISC microprocessor designed by Sun Microsystems and fabricated by Texas Instruments (Miho, Japan) in a 0.8 µm triple-metal BiCMOS process with **3.1 million transistors**. Presented at ISSCC and COMPCON in February 1992 and launched commercially on **May 19, 1992** in the **SPARCstation 10** (Sun's first desktop symmetric multiprocessor workstation), it integrated a 3-wide superscalar integer unit with cascaded ALUs, an IEEE-754 floating-point unit, a **Viking SPARC Reference MMU (SRMMU)** with 36-bit physical addressing and 65,536 contexts, a 20 KB 5-way instruction cache, and a 16 KB 4-way data cache. Systems operated either directly on MBus (`MCR.MBM = 1`, no L2) or via VBus paired with the external MXCC L2 cache controller (`MCR.MBM = 0`, 1–2 MB L2).

### Introduction year

- **1992** (ISSCC/COMPCON February 1992; SPARCstation 10 launch May 19, 1992) — ([Wikipedia: SuperSPARC](https://en.wikipedia.org/wiki/SuperSPARC), [Wikipedia: SPARCstation 10](https://en.wikipedia.org/wiki/SPARCstation_10), Blanck & Krueger, COMPCON Spring '92).

### Hardware distinctions (historical chip vs. this M1 RTL model)

| Property | Historical TI TMS390Z50 (Viking) | Source |
| --- | --- | --- |
| Architecture | SPARC V8 (32-bit big-endian, 3-wide in-order superscalar, HW `UMUL`/`SMUL`/`UDIV`/`SDIV`, `STBAR`, `FLUSH`) | SPARC V8 Manual (1992); Blanck & Krueger (1992) |
| `PSR.impl` / `PSR.ver` | `4'h4` (TI) / `4'h0` on SuperSPARC 3.x (`STP1020PGA` / SM50, SM51, SM60; `4'h1` on early 2.x SM40; `4'h4` on SM61) | Linux `cpu.c`; NetBSD `cpu.c`; QEMU `cpu.c` |
| Register windows (`NWINDOWS`) | **8** (8 globals + 8×16 windowed = 136 32-bit registers) | QEMU `cpu.c` |
| FPU | Integrated IEEE-754 FPU (`FSR.ver = 0`) | Linux `cpu.c`; QEMU `cpu.c` |
| Integrated MMU | Viking SRMMU (`MCR[31:24] = 8'h01` on 3.x; `8'h00` on 2.x), **36-bit PA**, **65,536 contexts** (`CTXR` mask `0xFFFF`), `CTPR` mask `0xFFFFFFC0`, `SFSR`/`TRCR` masks `0xFFFFFFFF`, 64-entry fully associative unified TLB, no async fault regs | Linux `viking.h`; NetBSD `cpu.c`; QEMU `cpu.c` |
| On-chip L1 caches | 20 KB 5-way I-cache (64-byte lines), 16 KB 4-way D-cache (32-byte lines); flash-clear ASIs `0x36`/`0x37` | NetBSD `cpu.c`; Linux `viking.h`; UC/ResearchGate table |
| Viking control/debug ASIs | `ASI 0x38` MMU Breakpoint regs (Value/Mask/Control/Status), `ASI 0x39` DCDR, `ASI 0x49`–`0x4B` counter breakpoints, `ASI 0x4C` Action register (`MIX = 0x1000`) | Linux `asi.h`, `viking.h`; QEMU `ldst_helper.c` |
| Clock / process / transistors | 33–60 MHz (TMS390Z50; SuperSPARC-II reaches 85–90 MHz), 0.8 µm triple-metal BiCMOS, 3.1M transistors | ISSCC/COMPCON 1992; Wikipedia |
| Package / power | PGA (`STP1020PGA`/`NPGA`/`APGA`); exact pin count and power rating omitted pending archival TI datasheet verification | Linux `cpu.c`; QEMU `cpu.c` |

This M1 architectural RTL model implements:
- Full **SPARC V8 Integer Unit** with `NWINDOWS = 8` (136 regs), `PSR.impl = 4'h4`, `PSR.ver = 4'h0` (parameterizable `PSR_VER`), iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV` with V8 clamping and `TT_DIV_ZERO = 8'h2A`, `STBAR`, `FLUSH`, `RDY`/`RDASR`, `WRY`/`WRASR`, and SPARC V7/V8 traps and interrupts.
- Integrated **Viking SRMMU** with **full 36-bit physical bus (`bus_addr[35:0]`)**: `MCR[31:24] = 8'h01` (`MBUS_MODE` / `BOOT_MODE_RESET` parameters), `CTPR` mask `0xFFFFFFC0`, `CTXR` mask `0x0000FFFF`, `SFSR`/`TRCR` masks `0xFFFFFFFF`, Boot Mode (`MCR.BM` routes I-fetches to `0xF_F000_0000 | pc[27:0]`), 36-bit bypass (`ASI 0x20`–`0x2F`), 3-level Context→L1→L2→L3 walk for 16 MB/256 KB/4 KB pages, `ASI 0x03` Flush/Probe, Table H-6 permissions, `R`/`M` writeback, `SFSR` `OW` + clear-on-read, diagnostic `0x1300`/`0x1400`, and `MCR.NF` data no-fault mode.
- **Viking architectural ASIs**: `ASI 0x36`/`0x37` (flash-clear stubs), `ASI 0x38` (36-bit Value/Mask with `LDA`/`STA`/`LDDA`/`STDA`, 7-bit Control, 4-bit Status clear-on-read), `ASI 0x39` (DCDR stub reading `0`), `ASI 0x49`–`0x4B` (counter breakpoint registers), and `ASI 0x4C` (Breakpoint Action Register, mask `0x1FFF`).

### Out of scope (explicit limits)
- **No silicon-equivalence claim**: single-issue multi-cycle synchronous bus FSM does not model the 3-wide superscalar in-order grouping / cascaded-ALU pipeline timing, `MCR.SB` store-buffer latency, 0.8 µm BiCMOS electrical characteristics, or PGA package pinout/voltage/wattage.
- **On-chip IEEE-754 FPU (`FSR.ver = 0`) omitted**: FP instructions raise `fp_disabled` (`tt = 8'h04`).
- **Caches, TLB, and MXCC omitted**: 20 KB I-cache, 16 KB D-cache, 64-entry TLB arrays, and external MXCC L2 cache controller (`ASI 0x02`) are not modeled; `MCR.IC`/`DC`/`SB`/`SP`/`AC`/`TC`/`DP` are writable register bits and `ASI 0x36`/`0x37`/`0x39` complete as architectural stubs.
- **Breakpoint registers are storage-only**: `ASI 0x38` and `ASI 0x49`–`0x4C` model architectural storage and clear-on-read semantics (matching QEMU) without live bus-comparison breakpoint trap injection.
- **No MBus/VBus electrical arbitration, SMP coherency, or OpenBoot ROM / SPARCstation 10 system integration**.

## Sources

- SPARC International, *The SPARC Architecture Manual, Version 8* (1992) — [LSU PDF](https://www.ece.lsu.edu/ee4720/sam.pdf), [swtch PDF](https://research.swtch.com/sparcv8.pdf)
- G. Blanck, S. Krueger, "The SuperSPARC Microprocessor," *Digest of Papers COMPCON Spring '92*, pp. 136–141, IEEE (Feb. 1992)
- F. Abu-Nofal et al., "A Three-Million-Transistor Microprocessor," *1992 IEEE International Solid-State Circuits Conference (ISSCC)* (Feb. 1992)
- Linux kernel: `arch/sparc/include/asm/viking.h`, `arch/sparc/include/uapi/asm/asi.h`, `arch/sparc/kernel/cpu.c`
- NetBSD kernel: `sys/arch/sparc/sparc/cpu.c` (`module_viking`, `viking_hotfix`, `getcacheinfo_sun4d`)
- QEMU: `target/sparc/cpu.c` (`TI-SuperSparc-50`), `target/sparc/ldst_helper.c`, `target/sparc/mmu_helper.c`
- [Wikipedia: SuperSPARC](https://en.wikipedia.org/wiki/SuperSPARC)
- [Wikipedia: SPARCstation 10](https://en.wikipedia.org/wiki/SPARCstation_10)

## Documents

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)
