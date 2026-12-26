# IBM 650 · functional target

[Issue 513](https://github.com/hevangel/ai_engineer/issues/513) · [Starting reference](https://opensimh.org/simdocs/i650_doc.html)

Bi-quinary decimal magnetic-drum computer with rotational-latency-aware addressing. Punched-card offices needed affordable arithmetic. The next instruction had its own address so a programmer could choose a spot approaching the drum head.

## Assumptions and limits

Positive ten-digit decimal subset 65, 15, 20, 01. Logical 50-slot rotation for instruction and data access. No distributor or card unit. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://opensimh.org/simdocs/i650_doc.html) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I650/i650_defs.h)

The model allocates 2,048 words of 40 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The test relocates the first operand to slot 1. Avoiding one extra rotation reduces the count from 122 to 72 while retaining the decimal answer 42. This is an original teaching input. No period software or manual example has been validated.
