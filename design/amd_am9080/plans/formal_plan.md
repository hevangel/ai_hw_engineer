# Formal plan

Derive ALU equations from the independently authored pinned C oracle and AMD
ANA correction; exhaustively prove combinational flags/results and covers.
CPU control proves stable transfer/architecture under READY stalls, bus
suppression in HOLD/fault, reset effects, retired-pulse boundaries, legal
bus-space decode, XTHL M4/M5 write order (H to SP+1 before L to SP) and HALT
8Ah status. Covers reach read/write/I/O, HOLD, wait, HALT (`8Ah`), XTHL write
states, fault and interrupts.
Control proofs do not substitute for full instruction/real-software checks.
