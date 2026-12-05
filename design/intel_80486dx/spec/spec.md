# Intel i486 DX specification

The first target is Intel's original 32-bit i486 with an integrated floating-point unit and an 8 KiB on-chip cache. The [November 1989 Intel data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf) (240440-002), §§5.1–5.3, pp. 73–74, defines a unified, physically addressed, four-way cache with 128 sets, 16-byte lines and one valid bit per line. In normal write-through operation, a store updates the cache on a hit and never allocates on a miss. The external write itself belongs to the future bus controller.

## Cache array interface

One physical byte address drives combinational lookup and identifies the target of any clocked operation. Bits [31:11] are the tag, [10:4] select the set and [3:2] select the 32-bit word. The word contains bytes in little-endian order. The `addr` port carries bits [31:2]. The caller aligns store data and byte enables to word lanes and splits accesses that cross a word boundary.

- A hit returns the cached word. A miss returns zero and deasserts the hit signal.
- A synchronous active-low reset or a flush clears all valid bits at the rising edge. Tag and data contents are irrelevant for invalid lines.
- Invalidate clears the matching line, regardless of which byte within the line is addressed. An absent line causes no change.
- Fill installs the entire 16-byte line atomically. The caller supplies the victim way on a miss. A fill for a resident address refreshes its existing way, preserving the uniqueness of valid tags in each set.
- A store updates the enabled byte lanes of the selected word only on a hit. An all-zero mask leaves the line intact.
- Reset and flush take priority, followed by invalidate, fill and store. Reads reflect current array contents and observe writes after the clock edge.

## Assumption ledger

The word interface, atomic fill, external victim selection, combinational lookup and operation priority are implementation choices for the standalone array. They model the stable cache state between transactions and require validation when the array is connected to the core and native bus. Intel §5.3 specifies the replacement policy and line-fill behavior that the future controller must implement.

Instruction execution, paging, CR0 cache policy, KEN#, bus bursts, write buffering, external snoop timing, integrated x87 and physical timing belong to later milestones.
