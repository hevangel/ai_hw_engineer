# IAS machine · functional target

[Issue 507](https://github.com/hevangel/ai_engineer/issues/507) · [Starting reference](https://www.ias.edu/ideas/electronic-computer-project)

40-bit von Neumann stored-program computer with two 20-bit instructions per word. Scientific calculations at Princeton needed a reusable store for data and instructions. Two orders fit side by side in a single word.

## Assumptions and limits

Textbook IAS left then right order format. Load, add, subtract, store, jump and zero as teaching stop. Two’s complement subset without MQ or drum. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.ias.edu/ideas/electronic-computer-project)

The model allocates 4,096 words of 40 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
