# LEO I · functional target

[Issue 511](https://github.com/hevangel/ai_engineer/issues/511) · [Starting reference](https://www.computinghistory.org.uk/sec/46234/LEO-Archive-at-CCH/)

EDSAC-derived British commercial data-processing computer. Lyons had to turn orders from tea shops into production figures before deliveries left. LEO adapted the EDSAC idea to a business schedule.

## Assumptions and limits

EDSAC-style short order demonstration on 17-bit quantities. A S T U E G Z subset. No LEO instruction compatibility or concurrent I/O claimed. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.computinghistory.org.uk/sec/46234/LEO-Archive-at-CCH/)

The model allocates 1,024 words of 17 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 13. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
