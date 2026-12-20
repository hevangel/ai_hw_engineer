# Am29027 test plan

## Oracle transcription guard (`--check-table`)

Before generating vectors, the Python model is pinned against exact
Python integer/rational arithmetic:

1. Data formats: hand-computed encodings for IEEE SP/DP (normals,
   denormals, ±∞, NaNs), DEC F/D/G (including reserved operands and
   the Am29027 field arrangement of Appendix C Table C1), IBM SP/DP
   (true zero vs floating-point zero) in both directions.
2. Rounding: each of the six RMS modes on halfway cases and overflow/
   underflow boundaries.
3. On-chip constants (Table 8) for every format.
4. Sign-change blocks (Tables 3-6) including the integer equivalents.
5. Directed instruction rows (Table 9) executed end-to-end through
   the register set.
6. Flag placement (Table 11) for every (format, operation) row.
7. Transaction behavior tables (write operand R/S/RS with the
   DREQT0/in-progress matrix) against hand traces.

## Lockstep simulation (primary gate)

The C++ driver replays generated transaction streams one clock per
step and compares, post-edge: CDA, DRDY, DERR, EXCP, the F-bus word
and output-enable, and (on demand via save-state streams) the full
internal state.

Coverage:

1. Directed operations per Table 9 for all nine formats, both
   precisions and mixed precisions.
2. All rounding modes; IEEE special values (denormals, NaNs,
   infinities, zeros); DEC/IBM reserved-operand and zero cases.
3. Every transaction request type, including back-to-back
   LSBs→MSBs, save-state sequences and state restoration.
4. Overlapped operations (temps parking, delayed reads),
   halt-on-error entry/exit, CDA wait states.
5. Pipeline mode: 2-stage ops, 3-stage MAC with the following-T
   rule, invalidation (mode switch, MAC-after-non-MAC, manual).
6. Mode register rewrites mid-stream (with the documented side-effect
   caveats — vectors only write mode when the pipe is drained).
7. Random seeded transaction streams (~4,000 steps) over the full
   request/operand space with state-reset checkpoints.

## Formal (SymbiYosys)

bmc/prove/cover on the transaction control unit and register state
(structural shadow with independently recomputed next-state
expressions; initial-state alignment assume; clk2fflogic not required
— single clock). Cover reaches every transaction type, both modes,
and the exception/halt paths.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis
(`-noabc`; the multiplier array does not converge under abc mapping
in practical time — documented in the script).

## Known verification limits (recorded in the final report)

- The Reciprocal Seed mantissa follows the predecessor-datasheet
  derivation (assumption ledger); real-chip seed values are not
  available for cross-check.
- Master/slave MSERR is tied Low (not observable in the RTL model).
- AC timing (timer-count minimums, setup/hold) out of scope.
