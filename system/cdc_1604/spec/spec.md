# CDC 1604 · 1960

[Issue 521](https://github.com/hevangel/ai_engineer/issues/521) · [Starting reference](https://bitsavers.trailing-edge.com/pdf/cdc/1604/031a_1604_Computer_Vol_1_Description_and_Operation_196012.pdf)

48-bit scientific machine with two orders per word. Engineers could place two 24-bit orders in one core word and use six index registers to move through data. This exercise follows the address calculation used by a scientific program.

## Assumption ledger

Manual-based ENI, LDA, LAC, ADD, SUB, STA and unconditional SLS subset. One’s complement. Stop freezes the order counter before the restart jump. No floating point, interrupts or peripheral channels.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #521](https://github.com/hevangel/ai_engineer/issues/521) · [Reference](https://bitsavers.trailing-edge.com/pdf/cdc/1604/031a_1604_Computer_Vol_1_Description_and_Operation_196012.pdf)

The RTL allocates 32,768 locations of 48 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 0. The regression probes location 12. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

Control Data 031a, Computer Volume 1, Description and Operation, December 1960, section 1, Instruction Format and Address System and entries 12–15, 20, 50 and 76 octal. A six-bit function, three-bit designator and fifteen-bit address occupy each half. The upper half is fetched first. B0 is unmodified. The test uses B1 and positive values. An original exercise uses the documented order codes.
