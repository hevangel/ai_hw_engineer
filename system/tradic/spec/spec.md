# Bell Labs TRADIC · 1954

[Issue 516](https://github.com/hevangel/ai_engineer/issues/516) · [Starting reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

Transistor logic for low-power computation. Airborne equipment had strict power and weight limits. Bell Labs built the experimental TRADIC for the US Air Force. The 1954 prototype preceded the lighter airborne version.

## Assumption ledger

Illustrative 16-bit serial adder with a fixed control sequence, three input registers and an output latch. Register size, wiring and sample data are teaching choices. No original instruction decoder or flight equipment.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #516](https://github.com/hevangel/ai_engineer/issues/516) · [Reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

The RTL allocates 16 locations of 16 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 0. The regression probes location 13. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

Each clock feeds a low-order accumulator bit and one input bit into a full adder. Register 10 is consumed first. After 16 pulses the accumulator is back in its original orientation. Carry out is discarded at each boundary. This demonstrates serial arithmetic only. The museum reference establishes the prototype history, not this invented datapath.
