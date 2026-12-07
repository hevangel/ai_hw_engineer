# Intel i486DX pipeline

This implementation targets Intel's original, single-clock write-through
i486DX. Intel describes overlapping instruction fetch, first decode, second
decode with effective-address generation, execution, and register write-back.
Its documented front end has 32 bytes of instruction prefetch storage.
[Intel hardware manual §2 and Figure 2-2](https://www.ardent-tool.com/CPU/docs/Intel/486/manuals/240552-001.pdf#page=49)
 · [Intel i486 microarchitecture paper](https://doi.org/10.1109/ICCD.1989.63352)

The first milestone implements those stages for a real-address-mode subset.
RESET starts at EIP FFF0h with CS F000h and hidden CS base FFFF0000h.
A far jump loads a real-mode CS base. The pipeline admits register moves,
ADD and XOR, aligned or unaligned word/dword MOV memory operands, short
jumps, immediate far jumps, NOP and HLT. The package exposes an unsupported
instruction stop so the incomplete instruction set is visible to tests and
integrators. Tests use the 1989 reset convention and the documented
address-generation interlock when a preceding instruction supplies a base
register. [Intel 240440-002 §§6.5 and 10.1](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

The fetch interface requests aligned little-endian words from a modeled
instruction-cache port. A request holds its address until acknowledged and
a taken branch discards a pending response from the old path. The data port
accepts byte addresses with returned data in the low bits, supports 16- and
32-bit MOV operands, and holds stalled requests. These are internal test
interfaces. Paging, protection, precise exception delivery, the unified
cache and its arbitration, the integrated x87 unit and
physical pins are subsequent milestones.

Four posted writes can leave EX before the data port acknowledges them.
When the buffer is empty, a ready port accepts a write directly. Queued
writes drain in order. A full buffer interlocks EX, and a concurrent
dequeue frees the head slot for the next write. Loads and HLT currently
drain the queue. Intel's conditional one-miss read bypass needs the
unified cache's hit information.
[Intel 240440-002 §6.3](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)
