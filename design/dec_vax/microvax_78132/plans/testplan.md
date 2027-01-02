# MicroVAX 78132 Testplan

- **Independent oracle:** real SIMH `vax` running assembled VAX floating-point and integer instructions with identical inputs.
- **Format edge cases:** dirty/clean zero, reserved operand (`sign=1, exp=0`), biased-rounding half-ULP ties, overflow, underflow (`FU=0` flush vs `FU=1` trap), divide by zero.
- **Coverage groups:**
  - `F_floating`, `D_floating`, `G_floating` `ADD`, `SUB`, `MUL`, `DIV`, `CMP`, `TST`, `MOV`, `MNEG`
  - All `CVT*` and `CVTR*L` conversions (including negative fractional ties and integer overflow `V=1`)
  - `EMODF`, `EMODD`, `EMODG`
  - `MULL`, `DIVL`, `EMUL`, `EDIV` (including `INT_MIN / -1` overflow and div-by-zero)
- **Pass rule:** bit-exact agreement on every packed output word, NZVC flags, and trap code vs SIMH `vax`.
