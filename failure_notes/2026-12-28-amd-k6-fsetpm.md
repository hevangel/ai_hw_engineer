# AMD K6: FSETPM raised exception 6, so Doom looped for ever

## What broke

`design/amd_k6/amd_k6`, found on 2026-12-28, at the first run of shareware Doom 1.9 on the RTL.

The K6 raised exception 6 for FSETPM (DB E4h). Doom's start-up code executes it. The vector there
was a bare IRET, so the processor ran the same instruction again for ever, with interrupts off.
FENI (DB E0h) and FDISI (DB E1h) behaved the same way.

## Root cause

Assumption A93 said that every x87 encoding missing from DS table 11 raises exception 6. These three
are missing there, but Intel's manuals say that later processors ignore them, and software of the
287 era relies on it.

Why the tests did not catch it: the directed rules `esc.invalid.dbe0`, `dbe1` and `dbe4` asked for
exception 6. They repeated the assumption. The random x87 programs use the host as their reference,
and they generate only the encodings of the table.

## Fix

The decoder treats DB E0h to E4h as instructions that do not wait, and the microcode does nothing
for E0h, E1h and E4h. CR0.EM and TS still give exception 7. The three rules were replaced by
`esc.nop*` rules. All `esc.*`, `nm.*` and `ferr*` rules pass.

## Prevention

An assumption about an undocumented or unlisted encoding needs a source for its behaviour on other
processors of the line, not only its absence from the table. Real software runs before a chip is
called complete (step 10 of the plan).
