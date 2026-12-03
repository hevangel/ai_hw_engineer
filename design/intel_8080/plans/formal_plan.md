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
in the core. `formal/intel_8080_native.sby` (bmc depth 32, prove k-induction
14, cover depth 60) checks T-state progression, SYNC/DBIN/WR_n windows, HLDA
boundaries, status/OE consistency, HALT wake and (bmc only) EI delay, XTHL
order and bounded progress. `run_mutation.sh` checks the properties are not
vacuous: 9 formal mutants must fail.

These controller properties do not prove complete instruction semantics;
independent opcode and historical-software regressions provide that check.
