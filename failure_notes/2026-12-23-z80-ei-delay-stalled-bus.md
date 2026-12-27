# 2026-12-23: Z80, interrupt taken straight after EI when the bus stalls

## What broke

`EI` must hold off a maskable interrupt until the next instruction has run. With
INT already pending, `EI; INC A` took the interrupt before `INC A` whenever the
bus was not ready on the first clock of the fetch. The native engine never is, so
there the delay never worked. An interrupt handler that ends in `EI; RET` would
have been re-entered before its `RET` and filled the stack.

An external review found it
([issue 291](https://github.com/hevangel/ai_hw_engineer/issues/291), finding 1).

## Why

`ei_block` was a counter that went down on every clock spent in the fetch state.
It counted clocks and not instructions. INT was tested at the end of the fetch, so
one stalled clock was enough to clear the counter first.

## Why the tests passed

`tb/int_harness.cpp` held `bus_ready_i` high in every test. With no stall, one
clock is one instruction. The native bench had no interrupt test at all.

The test also could not have failed for the right reason: it checked that PC
reached 0104, not which instructions had run.

## Fix

- `ei_block` is set by `EI` and cleared when the fetch of the next instruction
  completes. Acceptance is decided once, before that fetch is requested, so a
  request that is on the bus is never dropped.
- `run_int.sh` runs every case with 0, 1 and 3 stalled clocks, and checks the
  result of the instruction and the pushed return address. `run_native.sh` has the
  same case on the pins. Both fail on the old source.
- Two formal properties: INT is accepted only with the block clear, and the block
  clears only on a completed opcode fetch.

## Rule

Anything defined per instruction must be tested with a stalling bus. A bench that
always answers at once cannot tell a clock from an instruction.
