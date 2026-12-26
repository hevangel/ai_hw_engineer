# UNIVAC I · functional target

[Issue 510](https://github.com/hevangel/ai_engineer/issues/510) · [Starting reference](https://emulators.org/emulator/univac-1/)

Decimal alphanumeric commercial computer with mercury delay lines and UNISERVO tape drives. The US Census Bureau had millions of records to count. Tape reels brought alphanumeric records to a machine built around decimal arithmetic.

## Assumptions and limits

Positive numeric records only. Twelve BCD digits, compact teaching orders for read, add, write and stop. No character conversion or block buffering. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://emulators.org/emulator/univac-1/)

The model allocates 1,024 words of 48 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
