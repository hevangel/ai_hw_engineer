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
RTL. Vendor-specific boundary scan, package pins, BIST and electrical
timing remain open. DX2, DX4 and Enhanced Am486 revisions need separate
profiles.

The [486 architecture comparison](../../../intel_80486dx/spec/486_variant_comparison.md) records the evidence for reusing the execution, cache and x87 RTL.
