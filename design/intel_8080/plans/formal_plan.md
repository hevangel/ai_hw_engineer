# Intel 8080 formal plan

ALU assertions derive equations from the independently authored pinned Intel
C oracle. Prove all operation results and flags, with reachable covers for
all operations and both outcomes of Intel ANA's AC bit. Run BMC, induction
and cover; no AMD AC correction is applied.

Controller assertions prove reset and retention, stable transactions and
architecture under READY stalls, suppression under HOLD/fault, legal status
and space decode, and retirement boundaries. Reachable covers exercise
memory read/write, I/O, wait, HOLD, HALT, interrupt and fault.

Issue #319 additions: `!fault_o`, alias equivalence
(`op == canonical_opcode(raw_op)`), XTHL write order and halted status 8Ah
in the core. Interrupt-supplied cycles: every `bus_intack_o` cycle has status
23h, 2Bh or 03h, every requested cycle with status D0 set has `bus_intack_o`,
and OP_LO/OP_HI report 03h when injected and 82h otherwise (systems manual
p. 5-8; the earlier relaxation that allowed 82h under `bus_intack_o` is gone). `formal/intel_8080_native.sby` (bmc depth 32, prove k-induction
14, cover depth 60) checks T-state progression, SYNC/DBIN/WR_n windows, HLDA
boundaries, status/OE consistency, HALT wake and (bmc only) EI delay, XTHL
order, bounded progress and the T1 prediction: when T1 starts with the core in
BOUNDARY, the core's next request must equal the sequencer's `t1_status`
(status, address, INTA flag). Induction for the prediction would need
core-internal invariants, so the same check also runs as a simulation monitor
on every native run. `run_mutation.sh` checks the properties are not vacuous:
11 formal mutants must fail (including `native_predict_int` and
`func_inta_operand`).

These controller properties do not prove complete instruction semantics;
independent opcode and historical-software regressions provide that check.
