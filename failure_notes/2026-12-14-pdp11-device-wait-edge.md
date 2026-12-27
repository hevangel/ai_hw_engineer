# PDP-11: device DONE one instruction early at the end of a wait — 2026-12-14

## What broke and how it was found

`system/pdp11_am29xx` had been reported complete with the KL11 console and
the PC11 paper tape matching SIMH. Their directed tests, the paper-tape
loader and copy, and the UNIX boot lockstep were all identical to SIMH.
While adding the LP11 line printer, `tests/lp11.s` counted one poll fewer
than SIMH while waiting for a carriage return. A probe that polls through a
100-count wait showed the same error on the punch and on the console
teleprinter. A three-instruction poll loop agreed with SIMH; a
four-instruction loop counted 031 polls where SIMH counted 032.

## Root cause and why verification missed it

The microcode counts an instruction when it fetches it, and SIMH counts it
when it ends. A wait of 100 set by instruction W ends in SIMH after
instruction W+100, so a status read in W+100 still sees DONE clear. The RTL
completed the wait during W+100, so that read saw DONE set. An interrupt
was unaffected: in both models it is taken ahead of W+101. That is why the
interrupt-driven tests (`ttyint`, the paper-tape copy, UNIX) all matched.
No test polled a device whose read fell on the 100th instruction. Whether a
poll loop lands there depends on the loop length, and the existing loops
happened to miss it.

## Fix and re-verification

- `src/pdp11_io.sv`:
  - KL11 output, PC11 reader and punch, and LP11 waits now complete at
    W+101, so DONE shows from that instruction on.
  - Each device raises its interrupt request while W+100 runs. An
    acknowledge of that early request finishes the service at once.
  - A wait of 0 (LP11 printing characters) still completes within W.
  - Spec assumption A6 records the rule.
- New `tests/ttwait.s` polls through a teleprinter wait with three- and
  four-instruction loops (042, 042, 042, 032), identical to SIMH.
- The punch and printer probes, `lp11.s`, `ttyint`, `traps`, the device
  tests, the paper-tape load and copy, and the UNIX stages (boot, C,
  DC11 terminal, DECtape) are all identical to SIMH after the change.

## Lesson

A timing contract checked only through interrupts says nothing about
polls. A device-timing test should poll across the completion edge with
loops of different lengths.
