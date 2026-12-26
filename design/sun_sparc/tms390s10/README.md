# microSPARC (TI TMS390S10 / Tsunami)

Member issue: [#651](https://github.com/hevangel/ai_hw_engineer/issues/651) · Parent family: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642) ([Sun SPARC family](../README.md))

## Historical context and importance

The **Texas Instruments TMS390S10** (pre-production **TMX390S10**, Sun part **STP1010** / **STP1010TAB-50**, codename **Tsunami**) is a highly integrated single-chip **SPARC V8** 32-bit RISC microprocessor designed by Sun Microsystems and fabricated by Texas Instruments. Unveiled on **November 10, 1992** alongside the **SPARCclassic** (Sun 4/15) and **SPARCstation LX** (Sun 4/30) workstations, it consolidated the integer unit, Meiko-licensed floating-point unit, SPARC Reference MMU (SRMMU), on-chip L1 instruction and data caches, DRAM controller, and SBus interface onto a single 0.8 µm CMOS die (~800,000 transistors). It also powered portable systems such as the Tadpole SPARCbook 3.

### Introduction year

- **1992** (unveiled November 10, 1992) — Sun SPARCclassic and SPARCstation LX launch ([Wikipedia: SPARCclassic](https://en.wikipedia.org/wiki/SPARCclassic), [Wikipedia: microSPARC](https://en.wikipedia.org/wiki/MicroSPARC)).

### Hardware distinctions (historical chip vs. this M1 RTL model)

| Property | Historical TI TMS390S10 (Tsunami) | Source |
| --- | --- | --- |
| Architecture | SPARC V8 (32-bit big-endian, HW `UMUL`/`SMUL`/`UDIV`/`SDIV`, `STBAR`, `FLUSH`) | SPARC V8 Manual (1992) |
| `PSR.impl` / `PSR.ver` | `4'h4` (Texas Instruments) / `4'h1` (`0x41` in `PSR[31:24]`) | Linux `cpu.c`; QEMU `cpu.c` |
| Register windows (`NWINDOWS`) | **7** (8 globals + 112 windowed = 120 32-bit registers; microSPARC-II and SuperSPARC use 8) | QEMU `cpu.c` |
| FPU | Integrated Meiko-licensed FPU (`FSR.ver = 4`) | Linux `cpu.c`; QEMU `cpu.c`; Wikipedia |
| Integrated MMU | Tsunami SRMMU (`MCR[31:24] = 8'h41`), 64 contexts (`CTXR` mask `0x3F`), `CTPR` mask `0x007FFFF0`, `SFSR` mask `0x00016FFF`, `TRCR` mask `0x3F`, no async fault registers | Linux `tsunami.h`; NetBSD `cpu.c`; QEMU `cpu.c` |
| On-chip L1 caches | 4 KB direct-mapped I-cache, 2 KB direct-mapped write-through D-cache; flash-clear ASIs `0x36` / `0x37` | Linux `tsunami.h`; Wikipedia |
| Clock / voltage / process | 40–50 MHz, 5 V, 0.8 µm CMOS, ~800,000 transistors, ~2.5–3.25 W | Wikipedia (`microSPARC`) |
| Package | 288-pin TAB (`STP1010TAB-50`; note Wikipedia table also flags `225?` alongside `288`) | Linux `cpu.c`; Wikipedia |

This M1 architectural RTL model implements:
- Full **SPARC V8 Integer Unit** with `NWINDOWS = 7`, `PSR.impl = 4'h4`, `PSR.ver = 4'h1`, synthesizable iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV` with SPARC V8 overflow clamping and `TT_DIV_ZERO = 8'h2A`, `STBAR`, `FLUSH`, `RDY`/`RDASR`, `WRY`/`WRASR`, and all SPARC V7 instructions/traps/interrupts.
- Integrated **Tsunami SRMMU** (`MCR[31:24] = 8'h41`, `CTPR`, `CTXR`, `SFSR` clear-on-read + `OW`, `SFAR`, `TRCR`, diagnostic `0x1300`/`0x1400`, `ASI 0x03` Flush/Probe, `ASI 0x04` MMU regs, `ASI 0x20` Bypass, `ASI 0x36`/`0x37` cache flash clear, 3-level Context→L1→L2→L3 table walk for 16 MB/256 KB/4 KB pages, Table H-6 permission checking, `R`/`M` writeback, and `MCR.NF` No-Fault data mode).

### Out of scope (explicit limits)
- **No silicon-equivalence claim**: multi-cycle synchronous bus FSM does not model the 5-stage pipeline timing, interlocks, 0.8 µm CMOS electrical characteristics, or 288-pin TAB pinout/voltages.
- **On-chip FPU omitted**: FP instructions raise `fp_disabled` (`tt = 8'h04`).
- **Caches are architectural/uncached**: `MCR.IE`/`MCR.DE` are writable register bits and `ASI 0x36`/`0x37` complete cleanly, but cache line arrays and tag hits/misses are not modeled.
- **No DRAM controller or SBus electrical/DVMA interface**.
- **No system/computer or OpenBoot ROM integration scope**.

## Sources

- SPARC International, *The SPARC Architecture Manual, Version 8* (1992) — [LSU PDF](https://www.ece.lsu.edu/ee4720/sam.pdf), [swtch PDF](https://research.swtch.com/sparcv8.pdf)
- Linux kernel: `arch/sparc/include/asm/tsunami.h`, `arch/sparc/kernel/cpu.c`
- NetBSD kernel: `sys/arch/sparc/sparc/cpu.c`
- QEMU: `target/sparc/cpu.c`, `target/sparc/mmu_helper.c`, `target/sparc/helper.c`, `target/sparc/translate.c`
- [Wikipedia: microSPARC](https://en.wikipedia.org/wiki/MicroSPARC)
- [Wikipedia: SPARCclassic](https://en.wikipedia.org/wiki/SPARCclassic)

## Documents

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)
