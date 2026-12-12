# Bounded bus checks

Start with a synchronous reset, then leave every input unconstrained.
Use a separate countdown scoreboard to check acceptance, strobe duration,
stable address and eligibility, transfer count, first-word retention and
completion through ten steps. This covers a shortest burst plus extra
clocks. No eventual response is required from an unconstrained bus.
Simulation checks the full permutation independently.
