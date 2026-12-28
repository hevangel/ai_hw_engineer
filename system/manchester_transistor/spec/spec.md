# Manchester Transistor Computer · 1953

[Issue 515](https://github.com/hevangel/ai_engineer/issues/515) · [Starting reference](https://www.curation.cs.manchester.ac.uk/computer50/www.computer50.org/kgill/transistor/trans.html)

44-bit words on a 64-position magnetic drum. A 1953 experiment tested whether transistors could replace unreliable valves. The drum doubled as working storage. An order specified where to go next so that another rotation could sometimes be avoided.

## Assumption ledger

Prototype geometry. Four 11-bit syllables hold a teaching function, operand, next address and spare bits. Parallel load, add, subtract, store and stop only. No historical opcode or serial timing claim.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #515](https://github.com/hevangel/ai_engineer/issues/515) · [Reference](https://www.curation.cs.manchester.ac.uk/computer50/www.computer50.org/kgill/transistor/trans.html)

The RTL allocates 64 locations of 44 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 0. The regression probes location 24. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

The university account specifies one 64-word track on the prototype and four syllables per word. This exercise places the function in bits 43–33, operand in 32–22 and next order in 21–11. Only six address bits are connected. The last syllable is spare. No 1955 multiplier or B store is implied.
