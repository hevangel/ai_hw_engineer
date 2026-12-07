# Intel i486DX, early i486SX, and AMD Am486DX Bx

This comparison uses the November 1989 Intel i486DX specification and the
1993 single-clock, write-through Am486DX Bx. Both manufacturers reused the
486 brand across die revisions, so later clock multipliers, write-back caches,
and low-power features need their own part specifications.

## Common architecture

| Hardware | Intel i486DX | AMD Am486DX Bx |
| --- | --- | --- |
| Instruction front end | 32-byte prefetch queue, two 16-byte halves | 32-byte prefetch queue, two 16-byte halves |
| Integer execution | Pipelined fetch, two decode stages, execute, write-back | Pipelined integer core with analogous decode and execution blocks |
| Unified L1 | 8 KiB, 128 sets, four ways, 16-byte lines, write-through, read allocation, three-bit tree pseudo-LRU | Same documented geometry and policy |
| Address translation | 32-entry TLB with pseudo-LRU | 32-entry TLB with the cache's pseudo-LRU policy |
| Bus buffering | Four write buffers | Four write buffers |
| x87 | On-die arithmetic and register stack | On-die arithmetic and register stack |

The manuals' cache-hit timing tables also agree on a sample of 486
instructions. Register BSWAP takes one clock, XADD takes three, and CMPXCHG
takes six under the table assumptions. Intel's revision history moves CMPXCHG
to the same `0F B0/B1` encodings shown in the AMD table. The selectable
Intel A-step profile uses the earlier `0F A6/A7` form. These comparisons
cover the published behavior of selected operations.
[Intel 240440-002, opening diagram and §§4.5.5, 5.1–5.8, 6.3, 10.1 and 14](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)
 · [Intel 240552-001, internal architecture and pipeline](https://www.ardent-tool.com/CPU/docs/Intel/486/manuals/240552-001.pdf#page=49)
 · [AMD hardware reference manual, Figure 1-1 and §§5.1–5.8, 6.3 and 10.1](https://www.bitsavers.org/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)

The 1994 court findings identify the Am486DX product line, called the D series in the
case, as reverse engineered and state that they contained a bit-for-bit copy of Intel's 486
microcode. The court distinguishes that ROM from the custom circuit and package
connections used for in-circuit emulation (ICE). The evidence supports common
instruction sequencing at the microcode level and leaves the transistor
layout, physical implementation and undocumented timing open.
[AMD 1994 SEC exhibit, findings 12–27 and 61–64](https://ir.amd.com/financial-information/sec-filings/content/0000898430-94-000804/EX-99_1.txt#:~:text=The%20AMD%20%22D%22%20series%20486%20chips%20were%20produced%20by%20reverse%20engineering)

## Documented differences

- **Reset and identification.** The November 1989 Intel data sheet specifies
  CR0 `60000000h` and a stepping-dependent EDX value. AMD specifies CR0
  `60000010h`, with ET marked as one, and the Bx profile uses EDX `0411h`.
  Scope the Intel reset value to the reference revision when comparing it
  against AMD or later Intel parts.
  [Intel Table 6.2](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)
  · [AMD Figure 2-5 and Table 6-2](https://www.bitsavers.org/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)
  · [AMD BIOS identification guide](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/application-notes/19720.pdf#page=9)
- **Package debug and test.** AMD documents a four-bit IEEE 1149.1
  instruction register plus IDCODE and RUNBIST. Its Bx IDCODE fields are
  version `0h`, part `0411h`, manufacturer identity `009h` and a
  low one bit, giving the serial register value `00411013h`.
  The Am486DX had ICE microcode without the package connections needed to
  use ICE. The court records SMM for the DXL and DXLV package variants.
  [AMD §§8.5.2–8.5.3, Figure 8-6 and Table 8-6](https://www.bitsavers.org/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)
  · [AMD 1994 SEC exhibit, findings 16–27](https://ir.amd.com/financial-information/sec-filings/content/0000898430-94-000804/EX-99_1.txt)
- **Manufacturing and clocking.** AMD specifies a 0.7 µm CMOS process.
  Intel lists 1.0 µm and 0.8 µm generations of its i486DX. Examination
  of early Am486 parts identifies the 0.7 µm, 8 KiB die family and reports
  an integrated clock doubler enabled on later DX2 products. The Bx model
  represents the single-clock product. Cycle-for-cycle equivalence across Intel and AMD silicon paths
  remains unverified.
  [AMD §1.2](https://www.bitsavers.org/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf#page=13)
  · [Intel product history](https://www.intel.com/pressroom/kits/quickreffam.htm#i486)
  · [Am486 specimen measurements](https://x86.fr/the-ultimate-amd-486-die-packaging-guide/)
- **Intel SX numeric unit.** An early SX411 die photograph shows the
  DX-like floorplan with the numeric-unit area still present. A later
  SX679 die photograph shows a reworked layout without that area. For
  the RTL, the relevant contract is the absence of a usable numeric unit,
  including software emulation traps and the historical detection probes.
  [Early SX411 die](https://commons.wikimedia.org/wiki/File:Intel_486SX_SX411.jpg)
  · [Later SX679 die](https://commons.wikimedia.org/wiki/File:Intel_486SX_SX679.jpg)
  · [Detection probes measured on physical hardware](https://www.os2museum.com/wp/learn-something-old-every-day-part-xviii-how-does-fpu-detection-work/)

## RTL implications

Reuse the 386 execution blocks and 387 arithmetic as the functional
foundation. The shared 486 path already adds integrated x87 transport,
486 opcodes, cache controls, TLB replacement, and a 486 bus adapter. The
named wrappers supply reset identity and numeric-unit differences. A
387-versus-486 distinction belongs in that integration: FNINIT clears
the instruction and data pointers on both 486DX implementations. The
vendor manuals distinguish the standalone 387 behavior.
[Intel instruction reference, FINIT/FNINIT](https://datasheets.chipdb.org/Intel/x86/Intel%20Architecture/24319101.pdf#page=162)
 · [AMD software manual §2.81](https://www.ardent-tool.com/CPU/docs/AMD/486_5x86/18497_1.pdf#page=167)

The current executor fetches and executes through a state machine,
and its transaction-level write-through path waits for bus completion.
Overlapping pipeline stages, the autonomous prefetch queue and the four
posted write buffers remain outside the model. The identical Linux clock totals come from this shared
simulation. Hardware timing comparisons would need bus traces and
instruction timing tests on identified steppings. The AMD native package model exposes the separately testable TAP,
104-cell boundary register, and Bx IDCODE.
[Shared execution RTL](../../intel_80386/intel_80386dx/src/intel_80386_core.sv)
 · [Transaction interface specification](spec.md)
