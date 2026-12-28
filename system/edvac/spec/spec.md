# EDVAC · functional target

[Issue 508](https://github.com/hevangel/ai_engineer/issues/508) · [Starting reference](https://archives.upenn.edu/collections/finding-aid/upd8_4/)

44-bit serial binary computer with mercury delay-line memory and four-address instructions. A ballistic calculation required a sequence of operations on different quantities. EDVAC could specify both operands, the destination and the following instruction together.

## Assumptions and limits

44-bit teaching layout with four ten-bit addresses and a four-bit function. Add, subtract and stop only. Parallel store and modular integers. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://archives.upenn.edu/collections/finding-aid/upd8_4/)

The model allocates 1,024 words of 44 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 13. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
