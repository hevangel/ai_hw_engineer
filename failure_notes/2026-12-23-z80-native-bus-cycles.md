# 2026-12-23: Z80 native engine, data sampling, WAIT and refresh address

## What broke

Three defects in `zilog_z80_native.sv`, found by an external review
([issue 291](https://github.com/hevangel/ai_hw_engineer/issues/291), findings 3,
4 and 5). A real board would not have run with any of them.

1. **Data sampled after the strobes.** The core took `d_in_i` one clock after the
   last T-state, when MREQ and RD were already high. Memory that drives the bus
   only while it is selected returned nothing. In an opcode fetch the address had
   already changed to the refresh address. RD was also low in an interrupt
   acknowledge.
2. **WAIT stretched a cycle by one T-state at most.** WAIT was tested in one clock
   only. A slower device was cut off.
3. **Wrong refresh address.** The engine drove IFF1 on A15, zeros on A14-A7 and
   seven bits of R. The chip drives I on A15-A8 and R on A7-A0. RD stayed low into
   the refresh, and MREQ was not asserted for it.

## Why the tests passed

- The native bench answered with the memory byte at the current address on every
  clock, whatever the strobes did, and held WAIT high in every test. It compared
  T-state totals and nothing on the pins.
- The refresh address was wrong in the specification too. The text there, the RTL
  and the comments all came from one reading, and no test looked at the address.

## Fix

- Data is latched at the end of the T-state that ends the strobe.
- WAIT is sampled in T2, or in the last automatic wait, and the engine stays there
  with its strobes held.
- Refresh drives `{I, R}` with MREQ and without RD. The specification now cites
  Young, section 6.1, and the pin traces of the SingleStepTests/z80 corpus.
- `run_native.sh` drives data only under the strobes, compares the pins T-state by
  T-state for each kind of cycle, holds WAIT for 1, 5 and 40 clocks, and checks the
  refresh address. All of these fail on the old source.

## Rule

A pin-level bench behaves like the board: it drives data only when selected, and
it compares pins with a published timing diagram. A total of clocks does not show
that a cycle works.
