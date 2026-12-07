# Intel, AMD, and Cyrix 486 architecture comparison

This comparison uses the November 1989 Intel i486DX specification and the
1993 single-clock, write-through Am486DX Bx. The Cyrix comparison
covers the 386-socket Cx486SLC/DLC and the later 486-socket Cx486DX/DX2
(M7). Feature and timing claims apply to the named parts and reference
revisions.

## Intel i486DX and original Am486DX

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

## Cyrix SLC/DLC and DX/DX2

| Cyrix design | CPU and bus | L1 and floating point |
| --- | --- | --- |
| Cx486SLC / Cx486DLC | 386SX-compatible 16-bit or 386DX-compatible 32-bit bus. The DLC has overlapping fetch, decode, microcode access, execute and write-back stages, with a 16-byte prefetch queue. | 1 KiB unified write-through cache with four-byte lines. The DLC supports direct-mapped and two-way organization. Numeric instructions use a separate 387-compatible coprocessor when fitted. |
| Cx486DX / Cx486DX2 (M7) | 486 package and bus with write-back extensions, including dirty-line inquiry and burst write-back. Cyrix supplied its own integer core and FasMath-derived on-chip FPU. | 8 KiB unified four-way cache with 16-byte lines. The family supports write-through and write-back, with dirty state tracked by doubleword. |

Cyrix's Cx486DX/DX2 data sheet establishes the integrated FPU and the
write-back cache. The launch report describes the M7's effective-address
path as lacking Intel's dedicated address adder and reports a cycle cost
for address-dependent instructions. That is a useful hypothesis for
part-specific timing tests. The launch report and the later ST486 core
manual describe deeper write buffering, while Apple's note for its 66 MHz
Cx486DX2 board lists a one-longword write buffer. With these different
references, avoid assigning a single buffer-depth contract to all M7 parts.
[Cyrix DLC data sheet §§1.2–1.3](https://www.dosdays.co.uk/media/cyrix/Cyrix_Cx486DLC_Data_Sheet_May92.pdf#page=8)
 · [Cyrix DX/DX2 data sheet](https://datasheet.octopart.com/CX486DX2-V66QP-Cyrix-datasheet-180483413.pdf#page=1)
 · [Contemporary M7 briefing](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/071101.pdf)
 · [ST486 core manual, Figure 1-1](https://www.ardent-tool.com/CPU/docs/ST/486_5x86/st486.pdf#page=1)
 · [Apple Cx486DX2 board notes](https://leopard-adc.pepas.com/documentation/Hardware/Developer_Notes/Macintosh_CPUs-68K_Desktop/Mac_630_DOS_Compatibles.pdf#page=26)

Cyrix also exposes model identification through indexed I/O ports
`22h/23h` on the documented pre-CPUID parts that have DIRs.
The Cx486DX has DIR0 `1Ah` and the Cx486DX2 has `1Bh`.
The BIOS can first probe the flags after dividing 5 by 2, then
read the device registers. Some early SLC/DLC steppings lack the DIRs.
[Cyrix detection guide and Appendix A](https://www.ardent-tool.com/CPU/docs/Cyrix/detect.pdf#page=14)
 · [Cyrix BIOS writer's guide](https://dosdays.co.uk/media/cyrix/5x86/5XBIOSGD.PDF#page=6)

## Audit of the transaction reference RTL

The current Intel and AMD DX models implement tested 486 software behavior
with the `intel_80386_core` state machine. Fetch requests one byte at a
time until the decoder can form an instruction. Decode calculates the
effective address, execution waits on data transactions, and each
instruction retires before the next goes through those states. The
cache controller acknowledges write-through stores after the external
transaction. The 486 top intercepts the 386 coprocessor's pseudo-I/O
addresses and routes them to `intel_80387_cpi`. That keeps the protocol
off the external bus while retaining the 387-side request sequencing.
[Shared execution RTL](../../intel_80386/intel_80386dx/src/intel_80386_core.sv)
 · [i486 transaction top](../src/i486_reference.sv)
 · [Cache controller](../src/i486_reference_cache_controller.sv)

A fresh Verilator run using the existing reset ROM and trace harness
measured **16 clocks** between retirements for register BSWAP at ROM
offset `0012h` and **21 clocks** for register XADD at `001Bh`. Neither
interval contained an external transfer. Intel's cache-hit table gives
one and three clocks respectively under its stated conditions. The
firmware and Linux results qualify software behavior on the model.
[Intel 240440-002 §10.1](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)
 · [Reset ROM](../tb/reset_program.s)
 · [Trace harness](../host/trace.cpp)

A separate reset ROM cleared the arithmetic flags with SAHF, divided
AX=5 by BL=2, then read the flags with LAHF. In the default Intel RTL
and a re-elaboration of the shared top with the Am486DX Bx reset ID and
fixed ET settings, EFLAGS stayed at `00000002h` and LAHF returned
AH=`02h`. That matches the divide-flags
test published by Cyrix and used by Linux's pre-CPUID identification
routine. The Intel manual marks those arithmetic flags undefined for
DIV. Record this as a vendor-identification mismatch and measure flags
on the selected Intel and AMD steppings before assigning their values.
[Cyrix 5/2 test](https://www.ardent-tool.com/CPU/docs/Cyrix/detect.pdf#page=14)
 · [Linux Cyrix detection](https://kernel.googlesource.com/pub/scm/linux/kernel/git/jic23/iio/%2B/1da177e4c3f41524e886b7f1b8a0c1fc7321cac2/arch/i386/kernel/cpu/cyrix.c)
 · [Intel programmer's reference, DIV](https://bitsavers.trailing-edge.com/components/intel/80486/i486_Processor_Programmers_Reference_Manual_1990.pdf)

The measured DIV behavior resembles Cyrix. The model's 486-class burst
bus, 8 KiB write-through cache and internal x87 interface differ from
the 386-socket DLC. Its cache also lacks the M7's dirty-line write-back
path and Cyrix configuration registers. Even the DLC has an overlapping
pipeline and posted writes.

## Intel microarchitecture requirements

The [pipelined Intel project](../../intel_80486dx/) tracks this implementation separately.

Intel architect John Crawford described parallel address generation
as an explicit design decision for fast cached memory operations. He
also described reusing 387 arithmetic hardware and removing much of its
standalone command and data-transfer overhead. This supports retaining
arithmetic blocks and proven instruction semantics while implementing an
Intel 486 fetch/decode/address-generation pipeline and an integrated x87
issue, operand-transfer and exception path.
[Crawford oral history, pp. 29 and 32](https://archive.computerhistory.org/resources/access/text/2014/07/102746866-05-01-acc.pdf#page=29)
 · [Intel pipeline paper](https://doi.org/10.1109/CMPCON.1990.63682)

Use Intel's documented behavior as separate acceptance checks for
steady-state register retirement and cached base-address loads, the
32-byte autonomous prefetch queue and its branch redirects, the
address-generation interlock, four posted write buffers and locked/I/O
drain rules, and integer/x87 overlap with precise exceptions. Running an
OS remains a compatibility regression alongside these timing and bus
traces. The original Am486DX can reuse behavior supported by its manual
with independent checks for its stepping, pinout and test interface.
