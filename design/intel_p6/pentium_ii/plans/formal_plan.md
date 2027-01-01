# Combinational properties

Use Yosys SAT with unconstrained 64-bit operands and fixed opcodes.
Prove low and high interleave order, byte wraparound and signed and
unsigned byte clamps against widened mathematical comparisons. Require
valid for each property. Cover both saturation directions with real
instruction vectors. Other operations rely on native differential tests.

The retirement proof leaves opcode, operands, ModR/M, flags and
retirement unconstrained. Check that rejected instructions and faults
cannot request memory, and that no blocked or cancelled operation alters
the x87 environment or writes a destination. Successful operations clear
TOP, update empty bits and write exactly one destination except EMMS.
The proof relies on recognized for opcode legality, checked separately
in simulation. It does not model pipeline ordering.
