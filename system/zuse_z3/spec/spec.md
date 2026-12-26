# Zuse Z3 · functional target

[Issue 500](https://github.com/hevangel/ai_engineer/issues/500) · [Starting reference](https://zuse.zib.de/z3)

22-bit floating-point electromechanical computer with 64-word memory and punched-film instructions. Engineers needed to repeat long calculations for aircraft structures. A strip of film chose operations while relays held the numbers.

## Assumptions and limits

Positive normal addition only. Separate teaching film orders 01 load, 02 add, FF end. Truncation, no exceptional values or relay timing. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://zuse.zib.de/z3)

The model allocates 64 words of 22 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 10. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
