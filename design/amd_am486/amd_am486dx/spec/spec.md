# AMD Am486DX Bx contract

The initial model targets the original single-clock, write-through
Am486DX, using the Bx revision signature 00000411h. At RESET, the first
fetch is at physical FFFFFFF0h and CR0 is 60000010h. Bit 4 of CR0 reads
as one and ignores architectural writes. The original processor has
an integrated floating-point unit and an 8 KiB write-through cache.
[AMD Am486DX/DX2 Hardware Reference Manual, publication 17852A](https://bitsavers.trailing-edge.com/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)

The first profile keeps EFLAGS.ID fixed and treats CPUID as invalid.
AMD's BIOS identification flow uses the reset DX signature 041xh for
the standard Am486DX. [AMD BIOS development guide, Table 3-1 and Figure 3-1](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/application-notes/19720.pdf#page=9)

The word-transaction interface reuses the shared integer, cache and x87
RTL. A separate native package model adds the AMD test port described below.
DX2, DX4 and Enhanced Am486 revisions need separate profiles.

The [486 architecture comparison](../../../i486_reference/spec/486_variant_comparison.md) records the evidence for reusing the execution, cache and x87 RTL.

## Native package and test access

The PGA-style pin model exposes active-high RESET, the 32-bit address
and data interface with lane and parity pins, dynamic bus sizing, burst
handshakes, bus ownership controls, and the AMD four-wire TAP. It keeps
an independent power-on reset for the TAP model. Processor RESET leaves
the TAP state intact. Five rising TCK edges with TMS high also reset
the TAP and select IDCODE.

The four-bit instruction register scans LSB first and captures `0001b`.
The reset-selected Bx IDCODE is `00411013h`. The boundary register
follows §8.5.5 from WRCTL at the TDI end through A2 at the TDO end.
SAMPLE/PRELOAD captures pins without taking ownership and latches the
shifted values for a later EXTEST. EXTEST drives the boundary values
and control-cell output enables. TDO updates on falling TCK edges and is
enabled only in the shift states. BYPASS provides the one-bit serial
path. The private instructions emit zeros.

The RUNBIST scan returns the failure bit pending integration of the
original BIST sequence. The model exposes active-low pin values and
explicit output enables for motherboard simulation. Physical timing
and RESET/FLUSH three-state test mode are outside this first package
profile.
[AMD hardware reference manual, §§1.3, 6.5 and 8.5](https://www.bitsavers.org/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)
