# Z3 operator model

[Issue 500](https://github.com/hevangel/ai_engineer/issues/500) · [Raúl Rojas, Konrad Zuse’s Legacy, 1997](https://ed-thelen.org/comp-hist/Zuse_Z1_and_Z3.pdf)

Use Table 1 on p. 7 for opcode bits and the programming model and Horner listing on p. 8. A film row is one byte. Hex C0–FF reads store words 0–63, filling R1 first and then R2. Hex 80–BF stores R1 and releases it. Arithmetic leaves its result in R1 and clears R2. Hex 48 multiplies, 50 divides, 58 takes the square root, 60 adds and 68 subtracts. Hex 70 waits for keyboard entry and 78 displays R1 and stops for the operator. No branch instruction exists.

## Simulation interface

The maintenance bus maps the 64 data words at 0–63, 62 separate film rows at 64–125, keyboard at 126 and display at 127. The capacity of this strip is a panel choice. A deposit to 126 while stopped at input loads R1, clears R2 and advances the film. A deposit to 127 at display releases the stop. Blank or unknown film faults. Reset clears control synchronously and the host reloads the exercise. A step executes a whole row.

## Arithmetic

Bit 21 holds the sign, bits 20–14 a two’s complement exponent and bits 13–0 the fraction following an implicit one. Exponents −64 and 63 denote zero and infinity. Raw hexadecimal 0 denotes one. The model truncates to storage precision after each operation, flushes underflow to zero and overflows to signed infinity. Undefined operations fault. Internal guard digits, decimal conversion relays, overlapped cycles and relay timing are outside this model.
