# Fujitsu MB86900 (Sun-4 SPARC V7 Integer Unit)

Member issue: [#646](https://github.com/hevangel/ai_hw_engineer/issues/646) · Parent family: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642) ([Sun SPARC family](../README.md))

## Historical context and importance

The **Fujitsu MB86900** is the first commercial implementation of Sun Microsystems' **SPARC V7** (Scalable Processor ARChitecture) 32-bit RISC instruction set. Derived from the UC Berkeley RISC I/II research lineage (register windows, delayed branches, load-store datapath), SPARC was designed as an open, multi-sourced architecture to succeed Motorola 680x0 CPUs in Sun workstations.

The chipset consisted of two 20,000-gate, 1.2 µm CMOS gate arrays fabricated by Fujitsu Limited:
- **MB86900** — 32-bit Integer Unit (IU), ~110,000 transistors, no on-chip cache, rated up to 16.67 MHz (~10 MIPS at 16.6 MHz).
- **MB86910** — Floating-Point Controller (FPC), coordinating external Weitek WTL1164 (multiplier) and WTL1165 (ALU) chips to form the optional FPU.

It powered the Sun-4/110 and Sun-4/150 ("Cobra") workstations and the Solbourne Series4 multiprocessor systems. (The earlier Sun-4/260 and Sun-4/280 "Sunrise" machines used the Fujitsu SF9010 IU.)

### Introduction year

- **1986** — First silicon / introduction cited by [Wikipedia (MB86900)](https://en.wikipedia.org/wiki/MB86900) and [Wikipedia (SPARC)](https://en.wikipedia.org/wiki/SPARC).
- **1987** — Commercial workstation launch in the Sun-4 series ([Wikipedia (Sun-4)](https://en.wikipedia.org/wiki/Sun-4)).
- No month-level date is asserted.

### Hardware distinctions (historical chip vs. this RTL model)

| Property | Historical MB86900 | Source |
| --- | --- | --- |
| Architecture | SPARC V7 (32-bit big-endian, no HW MUL/DIV) | SPARC V8 Manual; Wikipedia |
| `PSR.impl` / `PSR.ver` | `0` (`Fujitsu`) / `0` (MB86900) or `1` (MB86901/1A) | SPARC V8 Manual (`sam.pdf`) |
| Register windows (`NWINDOWS`) | 7 (8 globals + 112 windowed = 120 32-bit registers) | SPARC V8 Manual |
| Clock | 14.28–16.67 MHz (Sun-4/110–150); MB86900/1A line up to 33 MHz | Wikipedia (MB86900 / SPARC) |
| Process / integration | 1.2 µm CMOS gate array, ~20,000 gates (~110,000 transistors), no cache | Wikipedia; COMPCON '88 papers |
| Package | 256-pin PGA (SPARC table) | Wikipedia (SPARC) |

This RTL model recreates the **architectural SPARC V7 Integer Unit (MB86900)** with `NWINDOWS=7`, `PSR.impl=4'h0`, `PSR.ver=4'h0`, full big-endian memory transactions with ASI output, delay-slot & annul control flow, traps, and windowed register file. It does **not** model 1.2 µm CMOS gate-array timing, electrical pinout/voltages, the external MB86910/Weitek FPU, or Sun-4 motherboard peripherals/MMU.

## Sources

- SPARC International, *The SPARC Architecture Manual, Version 8* (1992) — [LSU PDF](https://www.ece.lsu.edu/ee4720/sam.pdf), [swtch PDF](https://research.swtch.com/sparcv8.pdf)
- M. Namjoo, A. Agrawal, D. Clark Jackson, L. Quach, "CMOS Gate Array Implementation of the SPARC Architecture," *COMPCON Spring '88* (1988)
- L. Quach, R. Chueh, "CMOS Gate Array Implementation of SPARC," *COMPCON Spring '88* (1988)
- M. Namjoo, "SPARC implementations: ASIC vs. custom design," *HICSS-22* (1989)
- [Wikipedia: MB86900](https://en.wikipedia.org/wiki/MB86900)
- [Wikipedia: Sun-4](https://en.wikipedia.org/wiki/Sun-4)

## Documents

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Final report](report/final_report.md)
