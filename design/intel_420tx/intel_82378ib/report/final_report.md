# Verification report

`scripts/run_all.sh` passed on 2026-12-24 (Verilator 5.020, SymbiYosys with
Yices, Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, and PINCONNECTEMPTY and TIMESCALEMOD for the reused cores, waived) | pass |
| Formal | arbiter, BIOS timer and PCI target prove and cover pass |
| Simulation, block level | 847 checks, 0 failures |
| Simulation, from the PCI pins | 120 checks, 0 failures |
| Generic synthesis | 12212 cells, no latches |

Deliberate bugs inserted to see the tests fail, all caught: an off-by-one in
the ISA top of memory, a rotation that toggles every bank, a low page write
that keeps the high page, a subtractive sample point stuck at slow, and a
reserved page write that does not reach ISA.

## Limits

- No ISA bus, PCI master, buffers or scatter/gather; DMA is checked only for
  the addresses and grant it produces.
- No software has run against it and nothing has been compared with another
  implementation.
- One author read the data book for both the RTL and the expected values.
- The scan is OCR text; garbled values were resolved as noted in the spec.
