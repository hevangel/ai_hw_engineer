# Intel 8080: interrupt CALL operand bytes read without INTA status (#319 review)

Found by the external review of the #319 branch (2026-12-01), not by the design suite.

## What broke

Operand bytes of an instruction supplied by the interrupting device (CALL, JMP,
immediates after the INTA fetch) were read with status 82h, a plain memory read,
while the functional top raised its logical `bus_intack_o`. An 8228 decodes INTA
from status bit D0 and DBIN, so with 82h latched it would raise MEMR: memory at PC
would answer the second and third bytes instead of the interrupt port. The native
top passes the core status to the pins, so it had the same defect.

## Why the suite passed it

The status value and every check came from one reading of the manual ("the 8228
supplies INTA, the chip performs memory reads"). The formal property was relaxed to
accept 82h under `bus_intack_o`, the UVM scoreboard and `tb_bus_order` expected 82h,
and the native tests never ran an interrupt-supplied multi-byte instruction through
the 8228-style fixture, which decodes INTA from D0 and would have exposed it.

## Fix and evidence

Intel 8080 Microcomputer Systems User's Manual (September 1975), 8228 section p. 5-8:
the read strobes, INTA included, come from status bits combined with DBIN, and
"When using CALL as an Interrupt instruction the 8228 will generate an INTA pulse for
each of the three bytes." Operand bytes of injected instructions now use status 03h
(D0 set, MEMR clear). D0 is manufacturer-supported; the full byte is an ASSUMPTION
derived from 23h = A2h with MEMR cleared and D0 set, recorded in the spec ledger.

Checks restored or added: formal `bus_intack_o` implies 23h/2Bh/03h, D0 implies
`bus_intack_o`, operand cycles 03h when injected and 82h otherwise; UVM expects 03h;
`tb_bus_order` injected tests expect 03h; `tb_native` test E runs an interrupt CALL
through the fixture (23h, 03h, 03h, three INTA strobes, no MEMR, READY modes 0-2 and
the DD alias); mutants `func_inta_operand` (formal) and `t_inta_operand` (native tests)
restore 82h and are rejected.

## Prevention

When a status or strobe value is a system-controller contract, test it through a model
of that controller (here the 8228 fixture decoding D0/D7 with DBIN), not only against
the value the RTL emits. A formal property must not be widened to accept the RTL's
value without a cited source.
