# IBM 701 · functional target

[Issue 512](https://github.com/hevangel/ai_engineer/issues/512) · [Starting reference](https://opensimh.org/simdocs/i701_doc.html)

36-bit binary scientific computer with Williams-tube memory. Aircraft and weapons researchers needed to process large numerical models. The 701 used binary arithmetic and two half-word orders per storage location.

## Assumptions and limits

Positive full-word subset using 12-bit half-word addressing. No negative arithmetic, I/O or electrostatic refresh. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://opensimh.org/simdocs/i701_doc.html) · [Simulator opcode reference](https://github.com/open-simh/simh/blob/master/I7000/i701_cpu.c)

The model allocates 2,048 words of 36 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
