# Verification report

`scripts/run_all.sh` passed on 2026-12-24 (Verilator 5.020, SymbiYosys with
Yices, Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`, DECLFILENAME waived) | pass |
| Formal | arbiter and BIOS timer prove and cover pass |
| Simulation | 847 checks, 0 failures |
| Generic synthesis | 1312 cells, no latches |

Two deliberate bugs were inserted to see the tests fail: an off-by-one in the
ISA top of memory (7 failures) and a rotation that toggles every bank
(6 failures).

## Limits

- Not a working bridge: no bus interfaces or AT-compatible blocks.
- One author read the data book for both the RTL and the expected values. The
  data book's own examples (Tables 4-20, 5-2, 5-3, 5-19) reduce but do not
  remove that risk.
- The scan is OCR text; garbled values were resolved as noted in the spec.
