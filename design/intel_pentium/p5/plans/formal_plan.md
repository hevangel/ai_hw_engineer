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

The interrupt-frame harness drives CD imm8 with arbitrary reset,
acceptance, vector, stack, flag and data values after an initial reset.
Compare the sequence to an independent five-state one-hot model through
ten steps. Check FLAGS, CS, IP write addresses and payloads, vector reads,
the retained target IP, final CS and SP and unaffected GPRs. This is a
local check on the stack sequencer, not the interrupt system as a whole.

A CS-prefixed packet reaching six bytes must use 80h with a 16-bit
displacement, 81h with a displacement, C6h or C7h. Only CS/SS/ES-prefixed C7h
or CS/ES-prefixed 81h with a 16-bit displacement can reach seven bytes.
Check the prefix, opcode and addressing mode even for unsupported groups.
Include the final byte in stall checks.

Extend the six and seven byte prefix checks to CS/SS/ES TEST /0. Only
the word form with a 16-bit displacement can consume seven bytes.

Prove the direct far CALL stack write order, word addresses, destination
and resulting registers for arbitrary advance stalls and 16-bit SP.
