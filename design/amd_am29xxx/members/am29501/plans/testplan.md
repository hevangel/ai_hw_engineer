# Am29501 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one CP edge per vector; all
comb outputs checked at every step, register commits verified through
the following step's registered outputs).

Coverage:

1. Every Control Input Function Table encoding: DIO output select
   (4 sources + disable), MIO output select (8 sources + disable),
   all four source codes of each of the six registers (including
   every hold code), ALU R and S operand selection (all eight codes
   each), and the 16 ALU instructions (4 operations x 4 carry modes).
2. The functional-description flows: DIO -> A1/B1 loads with DIO
   driven from A2/A3/B2/B3; MIO -> A2/B2 with MIO driven from every
   legal source including DI and ALU; MI -> A1/A3/B1/B3; ALU steering
   to A2/A3/B2/B3 and MIO; the six-register pipelined ring (every
   register on its "preceding" source, data circulating); sign-extend
   operand (SE_IN bussed to all bits) with SE_OUT feeding a second
   slice's SE_IN; arithmetic zero operand.
3. Carry-mode sequences: normal cascade (COUT -> CIN across steps),
   carry inhibit (two-slice 16-bit, COUT forced low, P/G high), force
   carry (COUT high, G low), true-borrow subtractions with CIN = 0/1,
   logic operations with inactive carries.
4. Random sweeps: seeded random control words with independent
   integer-arithmetic verification of the ALU result/COUT/P/G/OVR,
   plus register-move checks against an independent shadow model of
   the mux tables.

## Formal (SymbiYosys)

- bmc depth 20 (smtbmc z3, clk2fflogic): commit contract via shadow
  registers for the six register file flops, the port output mux
  contracts (source and enable), ALU operand mux contracts, and the
  operating restrictions (I0/I1 disable overrides).
- cover: every register source code, every port source code, all 16
  ALU instructions, both port disables, ZERO assertion, sign-extend
  operand selection.
- k-induction prove is not attempted (documented Am29325 limitation:
  smtbmc induction cannot close shared-D equalities under clk2fflogic;
  abc pdr rejects the port structure).

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis.
