# Intel 8086 implementation plan

The specification and this plan were established before RTL. Keep the product confined to the chip and its verification environment.

1. Implement the segmented register/ALU datapath, effective addressing, byte aliases, data movement, stacks and branches. Establish independent physical-chip expectations, exact-PC tests and a historical manufacturer startup regression.
2. Complete decimal adjustment, calls/returns, software interrupts, strings/REP, shifts/rotates, multiply/divide, I/O and WAIT/ESC. Expand the physical corpus and run an unchanged historical application.
3. Complete NMI/INTR/trap selection, interrupt inhibition, HLT wakeup, interruptible WAIT/REP, HOLD and LOCK. Test saved CS:IP and actual following instructions, including original microcode quirks.
4. Integrate the six-byte queue and native minimum/maximum-mode BIU. Verify READY, lanes, I/O, INTA, QS, arbitration, odd-word ownership, reset phases and stale-prefetch behavior. Run the complete instruction corpus and unchanged historical application through both native modes.
5. Audit the manufacturer datasheet and external source against an explicit encoding/requirements ledger. Run strict lint, formal BMC/prove/cover, UVM, all independent corpora, directed controls, real software and synthesis on the final revision. Update the chip/index documentation and PR for human review.

The requested full-chip completion continues the existing feature branch and PR, without a system or board build. Any unmet documented requirement remains a gap; finite test agreement must not be presented as a mathematical guarantee of every state or original transistor timing. Final completion evidence is in the [report](../report/final_report.md).

## Back-to-back BIU transition (issue 320, done)

Step: select the next transfer at T4 as well as IDLE with ownership tracking, then verify with the pin-level spacing checker, formal ownership/scoreboard properties, the BIU requester sweep and mutation controls (all wired into `scripts/run_all.sh`). Follow-ups, not part of this issue: EU next-operand lookahead for EU-to-EU back-to-back, queue-resume timing (A8), a physical bus-trace temporal differential target, the full 8088 3,007,000-vector corpus and UVM execution under xezim.

## EU request handshake (issue 322, done)

Shared EU lookahead channel (`bus_next_*`) and BIU accept (`eu_next_accept_o`) for odd-word second halves and the second INTA (8088 only; the 8086 BIU keeps two idle clocks between INTA cycles per AP-67 figure 3E2); level request unchanged. Files: `intel_8086/src/intel_8086.sv`, both BIUs and chip wrappers. PR 324 review item 6: the shared EU also offers every independent intra-instruction pair (XCHG, LDS/LES/far pointer, CALL near/far [m], CALL far, RET far/IRET pops, interrupt entry reads and pushes, CMPS, REP MOVS/STOS/LODS element boundaries) and folds the skipped states into the hand-over edge. Out of scope: data-dependent pairs (RMW writeback, MOVS read then write, PUSH/POP m, CMPS/SCAS element repeat) and cross-instruction pairs.

## PR 324 review fixes (done)

Removed the vacuous BIU assertion, added the 8086 INTA two-idle-clock gap, extended the BIU sweep EU model (withdraw, change, HOLD and RQ/GT around chains), added joint EU + BIU formal (`formal/intel_8086_joint.{sv,sby}`) and extended the lookahead to every independent intra-instruction pair. Details: [verification plan](verification_plan.md).
