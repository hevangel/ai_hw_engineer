# 82424TX report

`scripts/run_all.sh` passed on 2026-12-25 (Verilator 5.020, SymbiYosys with
Yices and Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, PINCONNECTEMPTY waived) | pass |
| Formal | prove and cover pass |
| Simulation | core 360, processor bus 1234, PCI master 141972, with the 82378IB 58 checks; 0 failures |
| Register and attribute map comparison with 86Box (b9fb279) | 8744 values, 8 explained differences |
| Generic synthesis | 2233 cells, no latches |

Deliberate bugs, all caught: an off-by-one row boundary, a lock that leaves
SMRAM open, swapped read and write enables, IDSEL one bit low, and (by formal)
a lock that is ignored; on the bus, a line fill that keeps the CPU's byte
enables, no burst continuation, both interrupt acknowledges forwarded, a
shutdown counted as a master abort, and a dword write reaching CSE; on PCI,
an early DEVSEL# time-out, a retry reported as done, odd parity and a missed
target abort.

A first version of the properties read internal signals through hierarchical
names, which Yosys turns into one-bit wires. It failed, so nothing passed
falsely; the properties now sit in the core under `FORMAL`.

## Limits

- No data sheet for this chip. Register meaning rests on the sources tagged in
  the spec and on its assumptions.
- No DRAM or cache behaviour, no PCI target; no software has run.
- The PCI rules are from memory of the specification (A11). The test with the
  82378IB checks the two against each other, but both were written here, so a
  shared misreading would pass.
- The processor bus was checked only against a bus master written for this
  testbench from Intel's description, not against a 486 model.
