# Report: intel_43205

**Partial. The chip exists in RTL with all its documented pads, and does everything the specification describes except the points below. It has not been compared with an independent source.**

Not built: the ABCHK array buffer check (the manuals do not give its expected value, K56), Ripplemode reads and the row crossing check.

## Results

Command: `scripts/run_all.sh` (about three minutes on four CPUs).

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation, array blocks | About 440,000 checks (varies with the seed), 0 failures |
| Simulation, registers | 930,803 checks, 0 failures |
| Simulation, refresh | 310,640 checks, 0 failures |
| Simulation, storage | About 18 million checks (varies with the seed), 0 failures |
| Simulation, bus | About 7 million checks (varies with the seed), 0 failures |
| Simulation, errors and recovery | About 182 million checks in nine parts (most are state comparisons repeated each clock), 0 failures with seeds 1, 2 and 43205 |
| Simulation, complete chip at its pins | About 1.3 million checks, 0 failures with seeds 1 to 10 and 43205 |
| Pads | All 58 signal pads match the ports in name, width and direction |
| Formal, prove | All eight property sets pass |
| Formal, cover | 34 of 34 targets reached |
| Synthesis, Yosys generic | ECC 505 cells, address recognition 87, array mapping 64, registers 868, refresh 242, storage 1288 (with its ECC and mapping), array commands 173, bus monitor 300, bus side 5656, report line 254, bus switch 145, errors 769 (with those two), checker 234, core 9314, complete chip 9431. No latches, no signal with two drivers |

Fault check, stage 1: nine faults were put into copies of the RTL one at a time. Simulation caught all nine. The proofs caught six; the other three (range end, start address, partial type polarity) still give each word its own address, which is all the address property claims.

Fault check, stage 2: 16 faults, one at a time. Simulation caught all 16. The proofs caught six; the others concern exact values that the properties do not state.

Fault check, stage 3: 15 faults. The first run missed three, which showed gaps in the checks: loading the timer at Clear Memory, a request during a running cycle, and a register write during a cycle. With checks added, all 15 are detected (two make the simulation run into its time limit). The proofs caught 13.

Fault check, stage 4: 24 faults. The first run missed one in both simulation and proofs, Clear Memory starting before its reply was taken; a check was added. Now simulation catches 23, and the proofs catch 11 of the 20 in the storage controller, including the one that simulation misses (an access let in during Clear Memory). The array command block has no proofs.

Fault check, stage 5: 25 faults. The first run missed one in both, a timeout one clock too short; the test now compares every node's record of the bus each clock. All 25 are detected: 20 in simulation and the other five by the proofs, which catch 12 of the 24 in the bus blocks.

Fault check, stage 6: 29 faults. The first run missed 13. Three of those are covered by the bus proof or the register test. For the other ten the recovery test was extended: repeated errors from another bus or module, a failed module, damage found during recovery, a bad last message, a late line copy, which component reports, FRC on CTL and CHK, and INIT during a storage cycle. All 29 are now detected, 26 in simulation and three only by the bus proof.

Fault check, stage 7: 21 faults in the pad logic. The first run missed six. One showed a needless multiplexer, now removed. The test gained the two-checker case, the wake-up state and the check on DEIN# pulses. All faults left, 21 with one added later, are detected.

## Found while building

With the real 43204:

- **A repeated Force Bad ECC request shut down healthy memory.** If an error report came between the write and its acknowledgment, the BIU sends the request again. The MCU then found its own mark, took it for an uncorrectable error and reported the module. It now writes the mark again and reports nothing (K58).

After stage 7:

- **An error report that ended after the permanent error window could still count as a repeat.** The RTL decided by the start of the report. While specifying the 43204, two patents were found to decide by its end (K57). In the new test the old RTL switched buses for what should have been a transient error. The window now runs on during a report. Three faults put into this change are all detected.

Stage 7:

- **The stage 6 netlist was wrong.** `cmd_send` in `intel_43205_errors` was assigned in two `always_ff` blocks. Simulation behaved as intended, but Yosys tied the signal to 0, so in a synthesized chip no command would ever have sent its report. Yosys only warned, and `run_synth.sh` hid the warning and passed. The signal now has one driver, and `run_synth.sh` fails on such a warning; the old file fails that check.
- When INIT ended within a parameter read, the checker compared that DEIN# pulse as a storage cycle and reported the module as unsafe. The new pin test found it.
- The modelled BIU of the recovery test sent control code 000 in the last clock of a request instead of 001 (F-5). The RTL accepted both.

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
- The parameter phases and the array's data timing at the pins are assumptions (K54, K55). Delays are not modelled.
- Reply latency is a result of this design, not a documented figure (K37).
- Expected results come from the same manual as the RTL. See the [test plan](../plans/testplan.md).
- Check bit polarity is unknown (K3), so stored check bits may be inverted compared with the chip. Correction is the same either way.
