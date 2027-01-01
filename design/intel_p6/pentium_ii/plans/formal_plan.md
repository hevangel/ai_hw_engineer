# Combinational properties

Use Yosys SAT with unconstrained 64-bit operands and fixed opcodes.
Prove low and high interleave order, byte wraparound and signed and
unsigned byte clamps against widened mathematical comparisons. Require
valid for each property. Cover both saturation directions with real
instruction vectors. Other operations rely on native differential tests.
