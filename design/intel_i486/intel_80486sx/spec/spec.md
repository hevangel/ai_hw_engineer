# Early Intel i486SX contract

The initial profile represents an early, pre-CPUID Intel i486SX. The
family and model nibbles in EDX after RESET are 04h and 2h. The model
uses revision nibble zero by default, starts at physical FFFFFFF0h
and resets CR0 to 60000010h. ET remains set on architectural CR0 writes.
[Intel data book 241731-002, Tables 9-10 and 9-11](https://bitsavers.trailing-edge.com/components/intel/80486/241731-002_Intel486_Microprocessors_and_Related_Products_Jan95.pdf#page=180)

The integer core and 8 KiB write-through cache use the existing 486
transaction interface. The profile has no numeric unit. CR0.EM or
CR0.TS causes x87 ESC instructions to raise exception 7 (#NM) before any
operand transfer. WAIT is separate and takes #NM when MP and TS are both set.
[Intel system programming guide](https://www.intel.com/content/dam/support/us/en/documents/processors/pentium4/sb/25366821.pdf#page=384)

With EM and TS clear, the profile supports the boot-time probes used
by historical software. FNINIT completes, FNSTSW AX preserves the upper
16 bits of EAX and returns FFFFh in AX, and the 16-bit FNSTCW and FNSTSW
memory forms store FFFFh. The implementation takes #NM for the remaining
ESC forms in this configuration. A period Acer design describes the
FNINIT / control-word probe, and later measurements describe the
all-ones behavior on physical Intel SX hardware. Documentation describing
other behavior with EM clear does not cover those probes reliably.
[Acer patent US5761479A](https://patents.google.com/patent/US5761479A/en)
 · [Physical Intel i486SX measurements](https://www.os2museum.com/wp/learn-something-old-every-day-part-xviii-how-does-fpu-detection-work/)

The first top exposes the word-transaction interface. Native package
pins, the Intel487 SX upgrade socket, later CPUID-capable steppings,
BIST and physical qualification remain open.

The [486 architecture comparison](../../../i486_reference/spec/486_variant_comparison.md) describes the early and later SX die layouts.
