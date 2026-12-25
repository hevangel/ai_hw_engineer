# MicroVAX 78032 Testplan

- **Independent oracle:** real SIMH `vax` starting at identical initial `PC=0x200`, `SP=0x10000`, `PSL=0x041F0000`, and RAM image.
- **No land-tolerant tests:** every program asserts exact final `HALT` PC (both RTL and SIMH must halt at the expected label) plus bit-exact `R0–R15`, `PSL`, and output memory region.
- **Suites (`tb/run_programs.py`):**
  1. Directed ISA and all 21 addressing modes (literals, indexed, register/deferred, autodec/autoinc/deferred, immediate, absolute, B/W/L disp/deferred, PC-relative)
  2. DAL wait-state invariance (`+wait=0` vs `+wait=2`)
  3. 200+ randomized differential fuzz programs (integer, shift, bit-field, branch, and F/D/G floating ops)
  4. Realistic VAX software suite:
     - Sieve of Eratosthenes
     - Recursive Fibonacci & Quicksort (`CALLS`/`CALLG`/`RET`)
     - Kernel queue scheduler (`INSQUE`/`REMQUE` + `MOVC3`/`MOVC5`)
     - Variable-length bit-field codec (`INSV`/`EXTV`/`EXTZV`/`FFS`/`FFC`)
     - VAX floating-point math benchmark (`POLYF`/`POLYD`/`POLYG`, `EMODF`/`EMODD`, `ACBF`)
     - Privileged MMU, page-table, SCB exception & interrupt suite (`MAPEN=1`, `P0`/`P1`/`S0`, `TBIA`/`TBIS`/`TBCHK`, `PROBER`/`PROBEW`, `CHMK`/`REI`, User ACV `0x20`, `TNV` `0x24`, emulated opcode `0xC8`, `SIRR`/`SISR` + external IRQ)
