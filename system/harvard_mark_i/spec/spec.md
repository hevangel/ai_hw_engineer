# Harvard Mark I / IBM ASCC · functional target

[Issue 502](https://github.com/hevangel/ai_engineer/issues/502) · [Starting reference](https://chsi.harvard.edu/harvard-ibm-mark-1-manual)

23-digit decimal electromechanical sequence-controlled calculator. Producing mathematical tables by hand meant copying every intermediate result. A sequence tape could route one register into another automatically.

## Assumptions and limits

Unsigned 23-digit BCD counters. Compact teaching tape uses source, destination and control bytes. Control 1 adds, 2 copies, 0 ends. No multiplication or card peripherals. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://chsi.harvard.edu/harvard-ibm-mark-1-manual)

The model allocates 128 words of 92 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 67. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
