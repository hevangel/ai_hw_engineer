# Report: intel_43205

**Partial. `intel_43205_core` now does everything the specification describes except the points below, but it is not a complete chip and has not been compared with an independent source.** Stage 6 added error reports, retry, permanent error recovery, bus switching, shadow pairs, functional redundancy checking (FRC), the BCHK buffer check and all commands.

Not built: the top level with the documented pads, the ABCHK array buffer check (the manuals do not give its expected value), Ripplemode reads and the row crossing check.

## Results

Command: `scripts/run_all.sh` (about two minutes on four CPUs).

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation, array blocks | About 440,000 checks (varies with the seed), 0 failures |
| Simulation, registers | 930,803 checks, 0 failures |
| Simulation, refresh | 310,640 checks, 0 failures |
| Simulation, storage | About 18 million checks (varies with the seed), 0 failures |
| Simulation, bus | About 7 million checks (varies with the seed), 0 failures |
| Simulation, errors and recovery | About 143 million checks in eight parts (most are state comparisons repeated each clock), 0 failures with seeds 1, 2 and 43205 |
| Formal, prove | All eight property sets pass |
| Formal, cover | 34 of 34 targets reached |
| Synthesis, Yosys generic | ECC 506 cells, address recognition 98, array mapping 64, registers 870, refresh 242, storage 1289 (with its ECC and mapping), array commands 173, bus monitor 300, bus side 5649, report line 254, bus switch 145, errors 740 (with those two), checker 234, everything connected 9272, no latches |

Fault check, stage 1: nine faults were put into copies of the RTL one at a time. Simulation caught all nine. The proofs caught six; the other three (range end, start address, partial type polarity) still give each word its own address, which is all the address property claims.

Fault check, stage 2: 16 faults, one at a time. Simulation caught all 16. The proofs caught six; the others concern exact values that the properties do not state.

Fault check, stage 3: 15 faults. The first run missed three, which showed gaps in the checks: loading the timer at Clear Memory, a request during a running cycle, and a register write during a cycle. With checks added, all 15 are detected (two make the simulation run into its time limit). The proofs caught 13.

Fault check, stage 4: 24 faults. The first run missed one in both simulation and proofs, Clear Memory starting before its reply was taken; a check was added. Now simulation catches 23, and the proofs catch 11 of the 20 in the storage controller, including the one that simulation misses (an access let in during Clear Memory). The array command block has no proofs.

Fault check, stage 5: 25 faults. The first run missed one in both, a timeout one clock too short; the test now compares every node's record of the bus each clock. All 25 are detected: 20 in simulation and the other five by the proofs, which catch 12 of the 24 in the bus blocks.

Fault check, stage 6: 29 faults. The first run missed 13. Three of those are covered by the bus proof or the register test. For the other ten the recovery test was extended: repeated errors from another bus or module, a failed module, damage found during recovery, a bad last message, a late line copy, which component reports, FRC on CTL and CHK, and INIT during a storage cycle. All 29 are now detected, 26 in simulation and three only by the bus proof.

## Found while building

Stage 6 faults in the RTL, all fixed:

- An error report that stops the bus could leave the lock of a read-modify-write set or cleared wrongly in several rare cases, such as a storage cycle that outlives its request, or a married MCU still one access behind. The bus proof found most of them.
- A read-modify-write read that timed out released the lock even if the lock had been released and given to another processor in the meantime. **This was already in stage 5.**
- A married MCU that was behind lost a write its partner had finished, so the arrays differed.
- A disturbed copy of a report line could be taken for a second message.
- After a cold start, master and checker refreshed at different times, a false FRC error (K52).

Earlier stages:

A read-modify-write that timed out while it was being carried out kept the lock, so the memory stayed locked for good. A directed test found it. The lock is now taken only when the read has ended, and released if its reply times out (K38).

Table F-2 settles how data is placed on the bus, which the 43204 specification had listed as open: bytes are packed from the low half, whatever the address (J10).

Page C-4 says that Interchange clears the permanent bit of the error log. Pages 7-14, 10-3 and 10-7 say that it sets it. The RTL follows the majority (K15).

The specification said that an address error always stops a write. Pages C-16 and 10-2 limit this to Diagnostic bit 9 = 1. The specification was corrected, and the RTL follows the manual (K32).

## Tools

Verilator 5.020, Yosys 0.33, SymbiYosys tag `yosys-0.33`, z3 4.8.12, from Ubuntu packages and the SymbiYosys repository. **The project's Docker image, with newer pinned versions and xezim, was not used**, so the scripts still need a run there.

## Limits

- The storage cycle's length is an assumption (K26), set by parameters. The model is not cycle-exact.
- Reply latency is a result of this design, not a documented figure (K37).
- Expected results come from the same manual as the RTL. See the [test plan](../plans/testplan.md).
- Check bit polarity is unknown (K3), so stored check bits may be inverted compared with the chip. Correction is the same either way.
