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

Possible next stages: Socket 7 pin-level bus, L2 and PCI-master paths in the
top level, UHCI schedule engine, keyboard controller, a system under
`system/` that runs a period BIOS.
