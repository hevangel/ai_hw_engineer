# Verification report

`scripts/run_all.sh` passed on 2026-12-28 (Verilator 5.020, SymbiYosys with
Yices, Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, and PINCONNECTEMPTY and TIMESCALEMOD for the reused cores, waived) | pass |
| Formal | arbiter, BIOS timer, PCI target, PCI master, ISA controller, scatter/gather, line buffer, posted write buffer, ISA slave side and encoded chip selects: prove and cover pass |
| Simulation, block level | 847 checks, 0 failures |
| Simulation, from the chip pins | 490 checks, 0 failures |
| Register comparison with 86Box (b9fb279) | 4083 values, 89 explained differences |
| Generic synthesis (`-nofsm`, Yosys asserts while re-encoding the master) | 22046 cells, no latches |

Deliberate bugs inserted to see the tests fail, all caught: an off-by-one in
the ISA top of memory, a rotation that toggles every bank, a low page write
that keeps the high page, a subtractive sample point stuck at slow, a reserved
page write that does not reach ISA, a wrong byte swap condition, a short 8-bit
cycle, a missing retry during DMA and ignored 8-bit recovery bits.

For the DMA extensions, buffers and ISA masters six more were inserted, each
caught: no borrow when decrementing through a 64 KB boundary, EOP after every
scatter/gather buffer, no line buffer flush on release, a posted word written
twice, a 16-bit master's odd byte taken from the low lane and no wait for
MEMACK#.

The new tests found two defects in the new RTL before it was committed: the
4D6h/040Bh extended mode write picked the controller by the wrong address bit,
and the line buffer and the descriptor fetch deadlocked on the shared PCI
master.

The arbiter proof found one defect in the retry timer before it was committed:
a second retry on the timer's last clock ran it to zero with requests still
masked.

Eight bugs were injected into a copy of the new arbitration, DMA and chip
select logic (no SIO retry mask, guaranteed access grant not held, lock decode
inverted, preempted block not resumed, odd start address ignored, no
preemption, RTCALE# too long, registers closed to an ISA master). The pin-level
tests catch all eight; the grant-hold test was tightened after it first missed
one.

The request delay has its own test: the latency of compatible timing is eight
SYSCLKs more than type F's on channels 0, 2 and 5. Six injected bugs (no
delay, half a delay, the count not restarted, every timing delayed, software
requests delayed, a masked request preempting) are each caught.

Before this change any DREQ pin preempted a type A, B or F service, masked or
not and whatever the sense bit; only unmasked requests the arbiter sees do
now.

## Comparison with 86Box

It found one defect: the mask registers at 0Fh and DEh read zero, because the
reused 8237A has no read-back and the 82378IB does (data book 4.2.6). Fixed
with the `MASK_READ` parameter. It had escaped the testbenches, which never
read those ports. The other differences are 86Box behaviour that departs from
the data book; none led to an RTL change.

## Limits

- No software has used scatter/gather, the extended modes, the 8-byte buffer
  mode, write posting, an ISA master, LOCK#, the retry timer or guaranteed
  access time. Their tests were written by the author
  of the RTL from the data book's text; 86Box's IB does not give an independent
  comparison for them.
- The ISA master model is synchronous; asynchronous command edges, and the
  2.5 us IOCHRDY limit, were not checked.
- The items under "Not modelled" in the specification.
- Cycle lengths are counted in whole SYSCLKs; edges within a SYSCLK were not
  checked against the data book's waveforms.
- The only software run is in
  [saturn_486](../../../../system/saturn_486/report/final_report.md): a BIOS self
  test, and set-up firmware written here. Only register behaviour has been
  compared with another implementation.
- One author read the data book for both the RTL and the expected values.
- The scan is OCR text; garbled values were resolved as noted in the spec.
