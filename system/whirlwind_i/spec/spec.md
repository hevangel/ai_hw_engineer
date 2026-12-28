# Whirlwind I · functional target

[Issue 509](https://github.com/hevangel/ai_engineer/issues/509) · [Starting reference](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator)

16-bit parallel real-time computer with magnetic-core memory and CRT display. Flight simulation demanded quick reactions to changing controls. Parallel arithmetic and a display let an operator see an answer immediately.

## Assumptions and limits

Adaptation of the 1949 Summary Report, p. 37, via the simulator listing. Uses its added QH instruction, fixes the comparison at 6 to CA 51 and restores CA 49 from 53. The panel stops on the first positive addition overflow. Fraction products truncate. Only the orders in this exercise are implemented. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator) · [Program listing](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator/blob/d4f9e50f2af2d03001f2cf56d3e76792e3f29458/Code-Samples/Summary-Report-20-Test-Programs/Ax-squared-plotter-demo.lst)

The model allocates 2,048 words of 16 bits. Reset loads the exercise at order 32. Unlisted words are zeroed by the host bench. The console watches location 2. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The listing is an adaptation of the third-quarter 1949 report rather than a surviving production tape. The regression compares all 1,536 QD coordinates with signed integer products truncated after each multiply. With a fourfold increment it checks 384 points. The stop is a host exercise boundary implemented in RTL, not an original stop order.
