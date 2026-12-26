# IBM 704 · functional target

[Issue 514](https://github.com/hevangel/ai_engineer/issues/514) · [Starting reference](https://sky-visions.com/ibm/ibm704_soft.shtml)

36-bit binary mainframe introducing hardware floating point and index registers. Scientists wanted to work across many scales and traverse arrays. The 704 added floating point and three index registers to a 36-bit machine.

## Assumptions and limits

Positive integer CLA, ADD, STO, LXA and HTR subset. Index tags combine by OR. No floating point, channels or traps yet. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://sky-visions.com/ibm/ibm704_soft.shtml) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I7094/i7094_cpu.c)

The model allocates 32,768 words of 36 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 13. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
