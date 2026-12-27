# Final design report: Zilog Z80

## 1. Summary

The functional core implements the whole NMOS instruction set: the primary, CB,
ED, DD, FD, DD-CB and FD-CB pages with their undocumented encodings, MEMPTR, the
Q latch, NMI, interrupt modes 0, 1 and 2, and HALT with refresh. The native
engine drives the Z80 pins. Its bus cycles have the shape of the chip's, but it
does not reproduce instruction timing.

An external review
([issue 291](https://github.com/hevangel/ai_hw_engineer/issues/291)) found eleven
defects. All are fixed. Section 4 lists them.

- `src/zilog_z80_alu.sv`: byte ALU
- `src/zilog_z80.sv`: functional core on a transaction bus
- `src/zilog_z80_native.sv`: pin-level engine around the core
- `src/zilog_z80_defs.svh`: shared encodings

Out of scope: electrical behaviour, CMOS-only differences, the Z180, Z280 and
eZ80, and the TRS-80 board.

## 2. Verification

Tools: Verilator 5.055, Yosys and SymbiYosys from the project image.

| Check | Command | Result |
|---|---|---|
| Lint, both tops | `run_lint.sh` | PASS with `-Wall`; three waivers, explained in the script |
| ALU against superzazu/z80 | `run_alu.sh` | PASS, 648,328 cases, 0 mismatches |
| ALU negative control | `run_alu.sh --negative-control` | PASS, every case rejected |
| Instructions against superzazu/z80 | `run_instr.sh` | PASS, 7,168 compared, 0 mismatches. 104 of them leave out flags that this emulator does not model |
| SingleStepTests/z80 corpus | `run_corpus.sh` | PASS, 1,604 encodings, 1,604,000 cases, 5,590,854 bus transfers, 0 differences |
| Directed instruction tests | `run_isa.sh` | PASS |
| Interrupts and HALT | `run_int.sh` | PASS with 0, 1 and 3 stalled clocks per transfer |
| Native engine | `run_native.sh` | PASS: 16 instruction totals and the pin traces |
| Preliminary exerciser | `run_cpm.sh` | PASS, 898 instructions |
| ZEXDOC | `run_zex.sh zexdoc` | PASS, 67 of 67 groups |
| ZEXALL | `run_zex.sh zexall` | PASS, 67 of 67 groups |
| Formal | `run_formal.sh` | bmc (depth 40), cover and prove PASS |
| Synthesis, generic | `run_synth.sh generic` | 30,820 cells |
| Synthesis, iCE40 | `run_synth.sh ice40` | 4,498 LUT4, 371 flip-flops |

`run_all.sh` runs all of these. It skips the corpus unless `Z80_CORPUS` is set,
and ZEXDOC and ZEXALL unless `Z80_ZEX=1`, and prints what it skipped.

`run_zex.sh` splits each exerciser into twelve parts. The bench shortens the
program's own list of tests in memory after loading. The image files, code and
test vectors are unchanged, and each part must reach "Tests complete".

An earlier milestone also ran `8080pre.com` (PASS) and `tst8080.com`, which fails
at 01FB on any Z80 because arithmetic sets P/V to overflow and not to parity. They
were not run again.

No coverage was measured. No timing or area target is set.

## 3. Known limits

| Item | Effect |
|---|---|
| RTL frozen | no; primary page except I/O plus CB memory forms |
| Formal clean | yes for the implemented subset (bmc/cover/prove PASS) |
| Simulation coverage met | differential gates pass; coverage not measured |
| Lint clean | no errors; 18 warnings |
| Synthesis clean | yes, generic; no timing/area target |

This report is replaced as milestones land; each entry will cite the exact
command, input hashes and observed output.

## Addendum: clock enable and instruction-timed wrapper (SG-1000)

`ce_i` was added to the core (`zilog_z80_native` ties it high) with
`src/zilog_z80_timed.sv`. Re-run on Verilator 5.020 (width warnings waived):
ALU differential 648,328 cases, instruction differential 7,168 compared,
interrupt and native-timing tests, all passing; formal bmc/prove/cover passed
on a temporary copy of the configuration using yices and `proc -norom`.
`scripts/run_timing.sh`: 10,640 instruction cases, 18 HALT skipped, 0
mismatches. The CP/M exerciser step and Z80 synthesis were not re-run.
| The native engine has no internal T-states | `INC (HL)`, `JR`, `PUSH`, `CALL` and others take fewer T-states than on the chip |
| The native engine spends two idle clocks between bus cycles | Total instruction time is not the chip's. `run_native.sh` subtracts them for its totals |
| The native engine works in whole T-states | Strobes that move in the middle of a T-state on the chip move at a T-state boundary |
| `BUSRQ` has no output enable for the address and control pins | A board wrapper must use `BUSACK` |
| Mode 0 with a supplied instruction longer than one byte | PC is assumed to hold; see the assumption ledger |
| P/V fault of `LD A,I` and `LD A,R` on NMOS parts when an interrupt is accepted | Not modelled |
| z80test not run | The corpus checks MEMPTR and Q. z80test would be a second source |
| No CP/M application program run | Only exercisers have been run |
| ALU equivalence and decoder totality | Not proven formally; checked by simulation |

## 4. Issue 291

| # | Defect | Fix | Test that fails on the old source |
|---|---|---|---|
| 1 | INT taken straight after `EI` when the bus stalls | Acceptance is decided once, before the next fetch is requested | `run_int.sh`, `run_native.sh` |
| 2 | LDI/LDD F5 and F3 taken from the bus during the write | They come from the byte that was read | `run_isa.sh` |
| 3 | The native engine read data after its strobes ended, and drove RD in an acknowledge | Data is latched in the T-state that ends the strobe | `run_native.sh` |
| 4 | `WAIT` added one T-state at most | The cycle holds while `WAIT` is low | `run_native.sh` |
| 5 | Refresh address was IFF1 and seven bits of R | `{I, R}`, with a second MREQ pulse and no RD | `run_native.sh` |
| 6 | HALT ended on the NMI level, and stopped refresh | Only an accepted interrupt ends it; it repeats opcode fetches | `run_int.sh` |
| 7 | Mode 0 pushed PC for every byte | The supplied instruction is executed | `run_int.sh` |
| 8 | Undocumented flags, `OUTI` port address, `EX (SP),HL` order, R on acknowledge | As on the chip | `run_isa.sh`, `run_int.sh` |
| 9 | No MEMPTR and no Q latch | Both modelled | `run_isa.sh` |
| 10 | `run_all.sh` was the template | It runs every check | |
| 11 | Documents contradicted each other | Rewritten | |

One more defect turned up during the work: an NMI copied IFF1 to IFF2, so a nested
NMI lost the interrupt state. Young measured that the chip leaves IFF2 alone
(section 5.3). It is fixed and tested in `run_int.sh`.

Post-mortems:
[EI delay](../../../failure_notes/2026-12-23-z80-ei-delay-stalled-bus.md),
[LDI flags](../../../failure_notes/2026-12-23-z80-ldi-flags-bus-value.md),
[native engine](../../../failure_notes/2026-12-23-z80-native-bus-cycles.md).

## Addendum: interrupt timing after the review fixes

The reviewed core acknowledges `INT` without a preceding opcode fetch, which
the wrapper did not recognise (IM 1 took 12 T instead of 13 after a NOP). The
wrapper also added the interrupted instruction's internal states a second time.
The earlier test missed the latter because it interrupted only NOPs. Both are
fixed; `scripts/run_timing.sh` now covers NMI and IM 0/1/2 after NOP,
ADD HL,BC, PUSH BC and HALT: 10,654 cases, 18 HALT opcodes skipped, 0
mismatches. IM 0 with a non-RST instruction is not timed.

## Addendum: merge repair of the `ce_i` port

The benches added by the review fixes did not drive `ce_i`, so the core never
ran in them, and `tb/int_harness.cpp` carried a leftover fragment from the
branch merge and did not compile. Both are fixed. The formal properties assume
`ce_i` high. Re-run on Verilator 5.020 (width warnings waived): ALU,
instruction, directed, interrupt and native-timing tests pass, and formal
bmc/cover/prove pass with yices and `proc -norom`. The CP/M exerciser and the
SingleStepTests corpus were not run.
