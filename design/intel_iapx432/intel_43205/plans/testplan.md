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

## Later stages

| Stage | Tests |
| --- | --- |
| 2 | Every field in `mcu_registers.tsv`: initial value, access rights, reserved bits, warm against cold start; INIT pins from `mcu_init.tsv` |
| 3 | 77-clock default interval, 128 refreshes in 1.9712 ms at 5 MHz (C-25), scrub corrects a single error, spare bit |
| 4 | All access lengths and offsets, partial writes over single and double errors, Clear Memory |
| 5 | The 14 message formats of Appendix F; the arbitration example in US 4,473,880; reply order |
| 6 | Every error type, the bus switching table, shadow pairs |
| 7 | Bus traffic from a 43204 model. Real iAPX 432 software needs an oracle first |

Coverage collection is not set up. `scripts/run_coverage.sh` is still the unmodified template.
