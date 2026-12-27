# Test Plan: intel_43205

## Where expected results come from

There is no 43205 simulator, test vector set or chip to compare with. Expected values are taken from the tables in `../spec/*.tsv`, which `check_interconnect_tables.py` compares with other passages of the same manual. This finds RTL mistakes. It does not find a mistake in the manual, or a wrong reading shared by the RTL and the test. **An independent oracle is still needed for sign-off.** The test shares ledger choices K4, K5, K13 and K14 with the RTL.

## Stage 1 (done): `tb_intel_43205_array`

| Test | Content |
| --- | --- |
| Check bits | 64 words, against the syndrome table |
| Errors | For each word: no error, all 59 single errors, all 1711 double errors, forced bad ECC, correction disabled |
| Polarity | Everything repeated with inverted check bits (K3) |
| Address | 100,000 cases: range edges, all RAM types and partial types, against the table on C-8 and `mcu_slad_map.tsv` |

## Stage 2 (done): `tb_intel_43205_regs`

The test reads the bounds, INIT value and access rights of all 59 fields, and the direction of the 11 commands, from `mcu_registers.tsv`. After every clock it compares all 32 registers and the block's outputs with a model.

| Test | Content |
| --- | --- |
| INIT | 400 cold and warm starts with random pins; registers that survive a warm start; undefined power-up values |
| Access | 24,000 random clocks, about three quarters of them a read or write, with byte enables, to all 32 addresses |
| Hardware updates | Error reports, ECC errors, scrub errors, Force Bad ECC, Toggle, divorce, module off, bus state and refresh counters, at the same time as software writes |
| Bad parity | 50 INITs with a bad module ID or MACD parity: the chip stays locked, and nothing changes until the next INIT |

The rules that the table gives only in words (logs, collisions, bus state guard) are modelled by hand, so they share the reading in K15, K16 and K19 with the RTL.

## Stage 3 (done): `tb_intel_43205_refresh`

The refresh block runs with the real register and ECC blocks and a model of a 32K-word array that answers after random delays.

| Test | Content |
| --- | --- |
| Rate | 128 refreshes in 1.9712 ms at 5 MHz (C-25); scrub pass of about a second (8-10, for an assumed 256 Kbytes at 5 MHz); all 128 rows in one period |
| Order | Full rate under constant accesses; continuous refresh only in idle time; no timed request lost |
| Control | Disable and continuous refresh, short interval, interval 0, writing the address during a cycle, wrap at address 0 |
| Scrub | 300 damaged words: single and double errors with every setting of the three Diagnostic bits and a full or empty log |
| Clear Memory | Random array becomes zero with correct check bits, each word once; start during another cycle; array size respected |
| Warm start | Both decrementers keep their values |

The refresh rate is checked against the printed figure. The scrub pass is only a plausibility check, since 8-10 gives no array size or clock. The rest shares readings K20 to K24 with the RTL.

## Stage 4 (done): `tb_intel_43205_storage`

The storage controller and the array commands run with the real register, refresh, address and ECC blocks. A model of the memory board sees only the storage bus pins: it latches the address, returns data only after the access time, and writes on WE. A monitor predicts every operation from the board's contents.

| Test | Content |
| --- | --- |
| Random operations | 18,000 on 12 RAM setups, during refresh: all six kinds, with single and double bit errors, wrong address lines, spare bit changes and Diagnostic settings |
| Bus rules | No double drive, precharge, one write pulse with both halves sent, REFRESH, order of service |
| Commands | 720 rounds of Access Data, Access ECC Bits, Clear Location and Test Detection |
| Clear Memory | 16K words on each setup; 41 ms for 256 Kbytes at 8 MHz against "about 40 ms" (6-9, no clock given) |
| Spare bit | The procedure on 6-8: a burst of single errors after switching the spare in, none on the next scrub pass |
| INIT | 192 INITs around a write: the word is old or new, never mixed |

The spare bit procedure and the Clear Memory time come from other pages than the ones the RTL was built from. The rest shares readings K26 to K32 with the RTL.

## Stage 5 (done): `tb_intel_43205_bus`

Two complete MCUs (`intel_43205_core`), each with a model of its memory board, share one bus with four modelled BIUs. Message formats are read from `ic_bus_messages.tsv` (Appendix F). The BIUs arbitrate as in US 4,473,880 and queue for locks as in US 4,480,307.

| Test | Content |
| --- | --- |
| Random traffic | 800,000 clocks: all 15 message formats, every length and offset, overlapping addresses, contention, full pipeline, locks, register and array commands |
| Contents | Every reply against a byte model kept in bus order; both arrays compared at the end |
| Bus rules | One driver, parity, control codes, grants before replies, and the same count of grants and waiting requests in every node, each clock |
| ECC | Uncorrected data with a report, corrected data without one when staging, uncorrectable errors, Force Bad ECC |
| Parity | Request with a bad check bit: not carried out, or ignored with detection off |
| Timeout | No node addressed; a node busy with Clear Memory; queue full; lock after a timeout |

## Stage 6 (done): `tb_intel_43205_recovery`

Two modules, each a master and a checker with one memory board, on two buses with modelled BIUs that pass reports on, retry and switch. The module, bus and log state of every MCU is compared with a model each clock. Error types, areas and permanent errors come from `ic_error_types.tsv`, bus states from `ic_bus_transitions.tsv` (Figure F-2 with J1 and J2).

| Part | Content |
| --- | --- |
| storm | 240,000 clocks of traffic with about 1000 random reports: parity, ECC, line glitches, simultaneous errors; every processor retries, and the arrays are compared at the end. Both separate modules and a married pair |
| permanent, elsewhere | All 11 error types from four places: once, twice with a pause, twice in the window, and twice from different buses or modules |
| switch | Every legal state, event and configuration of the bus states |
| commands | 17, 1B to 1F from either component; Test Detection with one detector that does not trip |
| checking | A fault on each SLAD, array, CTL, CHK and MBOUT pin, three pairs of MACD lines, and the BCHK loop |
| lines | Swapped roles, stuck and late line copies, a bad first or last message, damage found during recovery, a failed module |
| edge | The same error again, its report ending from well before to after the end of the window, including the last clock and one and two clocks later (K57) |
| late | Reporting disabled, reporting delay, the passive partner's late error (5-11) |

The meaning of each table row, and K39 to K53, are shared with the RTL.

## Stage 7 (done): `tb_intel_43205`

A master and a checker share a bus, a memory board and the report lines, through the pads only. Inputs are valid just around the clock edge that the specification's section 8.1 gives and are random otherwise. `scripts/check_pins.py` compares the ports with `mcu_pins.tsv`.

| Test | Content |
| --- | --- |
| Timing | Every output changes only at its edge. No pin has two drivers, in INIT too |
| INIT | 40 to 100 clocks; 150 random parameter sets read back from the registers; bad parity; INIT during a one-byte write; waking up in the longest storage cycle |
| Traffic | 1600 random reads and writes of 1 to 16 bytes, both role assignments, no false report |
| Faults | Each of the 46 compared pins shorted high; the report type must match `mcu_pins.tsv` |
| Roles | Two checkers and no master: all shared pins stay idle |
| Commands | Interchange: report, last message, BUSSEL, error log |

The board model shares K54 and K55 with the RTL.

## Later stages

| Stage | Tests |
| --- | --- |
| Open | Bus traffic from a 43204 model. Real iAPX 432 software needs an oracle first |

Coverage collection is not set up. `scripts/run_coverage.sh` is still the unmodified template.
