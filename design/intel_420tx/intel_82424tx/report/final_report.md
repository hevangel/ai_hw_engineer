# 82424TX core report

`scripts/run_all.sh` passed on 2026-12-25 (Verilator 5.020, SymbiYosys with
Yices and Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, PINCONNECTEMPTY waived) | pass |
| Formal | prove and cover pass |
| Simulation | 360 checks, 0 failures |
| Register and attribute map comparison with 86Box (b9fb279) | 8744 values, 8 explained differences |
| Generic synthesis | 1152 cells, no latches |

Deliberate bugs, all caught: an off-by-one row boundary, a lock that leaves
SMRAM open, swapped read and write enables, IDSEL one bit low, and (by formal)
a lock that is ignored.

A first version of the properties read internal signals through hierarchical
names, which Yosys turns into one-bit wires. It failed, so nothing passed
falsely; the properties now sit in the core under `FORMAL`.

## Limits

- No data sheet for this chip. Register meaning rests on the sources tagged in
  the spec and on its assumptions.
- No bus, DRAM or cache behaviour; no software has run.
