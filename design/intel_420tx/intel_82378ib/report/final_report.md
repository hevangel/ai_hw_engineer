# Verification report

`scripts/run_all.sh` passed on 2026-12-24 (Verilator 5.020, SymbiYosys with
Yices, Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, and PINCONNECTEMPTY and TIMESCALEMOD for the reused cores, waived) | pass |
| Formal | arbiter, BIOS timer, PCI target, PCI master and ISA controller prove and cover pass |
| Simulation, block level | 847 checks, 0 failures |
| Simulation, from the chip pins | 155 checks, 0 failures |
| Register comparison with 86Box (b9fb279) | 4083 values, 89 explained differences |
| Generic synthesis (`-nofsm`, Yosys asserts while re-encoding the master) | 13414 cells, no latches |

Deliberate bugs inserted to see the tests fail, all caught: an off-by-one in
the ISA top of memory, a rotation that toggles every bank, a low page write
that keeps the high page, a subtractive sample point stuck at slow, a reserved
page write that does not reach ISA, a wrong byte swap condition, a short 8-bit
cycle, a missing retry during DMA and ignored 8-bit recovery bits.

## Comparison with 86Box

It found one defect: the mask registers at 0Fh and DEh read zero, because the
reused 8237A has no read-back and the 82378IB does (data book 4.2.6). Fixed
with the `MASK_READ` parameter. It had escaped the testbenches, which never
read those ports. The other differences are 86Box behaviour that departs from
the data book; none led to an RTL change.

## Limits

- No ISA masters, buffers or scatter/gather; only compatible DMA timing.
- Cycle lengths are counted in whole SYSCLKs; edges within a SYSCLK were not
  checked against the data book's waveforms.
- The only software run is the BIOS self test of
  [saturn_486](../../../../system/saturn_486/report/final_report.md), which
  does not configure this chip. Only register behaviour has been compared with
  another implementation.
- One author read the data book for both the RTL and the expected values.
- The scan is OCR text; garbled values were resolved as noted in the spec.
