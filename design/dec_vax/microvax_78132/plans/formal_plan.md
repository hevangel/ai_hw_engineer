# MicroVAX 78132 Formal Verification Plan

- **Engine:** SymbiYosys (`sby`) with Z3/Bitwuzla/SMT-BMC inside `hevangel/ai-hw-engineer:latest`.
- **Tasks:** `bmc` and `cover` in `formal/dec_78132.sby`.
- **Properties (`formal/dec_78132_props.sv`):**
  1. Initial reset drives `cmd_ready=1`, `resp_valid=0`.
  2. Reserved-operand (`sign=1, exp=0`) inputs always yield `TRAP_RESOP` across `F`/`D`/`G` floating ops.
  3. True zero (`exp=0, sign=0`) canonicalizes to all-zero result with `Z=1, N=0, V=0` on `MOV`/`MNEG`/`TST`/`ADD(0,0)`/`MUL`.
  4. `MOVF`/`MNEGF` on non-zero finite inputs preserve magnitude and exponent, flipping only sign for `MNEGF`.
  5. Handshake invariants: `resp_valid` pulses only after an accepted command, never concurrently with reset.
- **Non-vacuity covers:** reach `F`/`D`/`G` add, sub, mul, div, reserved-operand trap, overflow trap, and underflow flush/trap.
