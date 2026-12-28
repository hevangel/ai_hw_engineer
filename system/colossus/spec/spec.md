# Colossus · functional target

[Issue 501](https://github.com/hevangel/ai_engineer/issues/501) · [Starting reference](https://www.tnmoc.org/rebuilding-colossus)

Programmable streaming electronic digital codebreaking machine using vacuum tubes and patch panels. Wartime operators needed to examine very long streams of punched paper. A photoelectric reader scanned a loop repeatedly at electronic speed.

## Assumptions and limits

Exhibit of five-channel transport and frame counting only. Synthetic end marker 32. No cipher processing. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.tnmoc.org/rebuilding-colossus)

The model allocates 256 words of 6 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 13. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
