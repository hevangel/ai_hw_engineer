# Implementation plan

1. Collect the AMD data sheets and BIOS note; record them in the
   [bibliography](../references/bibliography.md).
2. AMD-640: configuration space, decode, DRAM address map and controller,
   refresh, ECC, L2, PCI initiator, arbiter, top level.
3. AMD-645: configuration spaces, legacy I/O around the existing PC/AT chip
   designs, IDE bus master, USB registers, power management, steering.
4. Independent oracle: 86Box's VIA models compiled unchanged from the pinned
   submodule with local stub functions (`oracle/`).
5. Verification: directed checks and PCI enumeration, differential
   comparison, formal proofs, lint, synthesis.

6. Second stage: PCI-master path to DRAM through the L2, both chips on one
   PCI bus, open pages, keyboard controller, Ultra DMA, UHCI schedule engine,
   Socket 7 pins and a firmware boot on the repository's Pentium core.

7. Third stage: write-back L1 with inquire cycles, IDE programmed I/O, a board
   initialisation routine and a disk boot.

Possible next stages: a system under `system/`, a period board BIOS if one can
be obtained legally.
