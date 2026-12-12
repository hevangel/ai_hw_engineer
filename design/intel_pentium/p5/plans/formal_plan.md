# Bounded bus checks

Start with a synchronous reset, then leave every input unconstrained.
Use a separate countdown scoreboard to check acceptance, strobe duration,
stable address and eligibility, transfer count, first-word retention and
completion through ten steps. This covers a shortest burst plus extra
clocks. No eventual response is required from an unconstrained bus.
Simulation checks the full permutation independently.

For D1, count accepted bytes and retain the first address and opcode
independently. Check reset, acceptance, stalled packet stability, maximum
length and unsupported stops over ten steps with arbitrary input and
backpressure after initial reset. This checks packet control only.
