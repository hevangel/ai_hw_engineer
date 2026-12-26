# Status report: ATI EGA Wonder

Status: **full card in RTL** (spec 5.13): gate array + IBM EGA model + ATI ROM, standard-mode frames verified. Not done: extended clocks, monitor conversion. Earlier checkpoints below.

## Acceptance status for issue #517

| Criterion | Status |
| --- | --- |
| Exact sourced board/chip revision and register specification | **Partly advanced.** The ATI extended registers (1CEh/1CFh, indices B1-BD) are now recovered from ATI's 800+ utilities, spec section 5. Board/chip revision and the 1987 board's own registers are still unconfirmed. Earlier finding: Manual ed. 2.3 read in full; it gives BIOS calls, switches, jumpers and modes but no registers or chip name. The photographed rev 1 board (P/N 16892) carries four Chips & Technologies EGA chips and an ATI gate array marked SCX6244; "16800 / 18700" and "18800" do not apply. See [spec](../spec/spec.md). |
| Specification, implementation plan, documented assumptions | **Partial.** Draft spec with ledger and plan written; spec marked not ready for RTL. |
| Synthesizable SV model, independent oracle, authentic DOS checks | Not started. |
| Reproducible verification report and limitations | Not started. |

Original-board checkpoint: BIOS v4.03 was dumped and examined; its ATI registers are at 2C8h/2C9h with indices 00h-1Eh, unlike the 800+. Per-index map recovered from the BIOS (spec 5.8): SoftSense is an NMI trap with a 6-entry capture FIFO at indices 20h-2Bh; indices 18h/19h point to the current EGA parameter table, 1Ah holds the mode, 10h the CRTC offset. Confirmed rows are checked against mode-set traces; the rest are inferred from code.

SoftSense checkpoint (spec 5.9): `scripts/check_softsense.py` runs ATI's GSDEMO1.COM through ROM v4.03 with a trap stub. Result: **8/8 checks pass** (76 trapped writes; CRTC data writes replaced by the mode 3 table; 3D8h=0Ah gives mode 4 with the 0254h table; 3D9h=30h gives palette 00 13 15 17; 3D8h=2Dh gives mode 2). A port-code mutation fails 6 of 8. The trap stub is itself an assumption (spec ledger A6), so this checks agreement between the ROM, the stub and CGA semantics; it does not verify the gate array. No RTL exists yet.

Test checkpoint (spec 5.10): `scripts/run_checks.sh` fetches and hash-checks the inputs, then runs `check_softsense.py` (10 checks, including SMS ENAB/DISAB before GSDEMO1) and `check_directed.py` (17 checks: IBM CGA mode-register values, word and byte OUTs, Hercules config and graphics). **27/27 pass** from a clean work directory. The hardware trap rule (ATI 00h bit 3 enable, 01h bit 2 replay mask; ledger A8) matches the CS-based oracle in every BIOS mode set, GSDEMO1 and 14 SMS.COM keywords, with no ROM self-traps; moving the enable bit drops GSDEMO1 to 0 traps. Found and fixed in the bench: ROM mapped as RAM (mode 6 clears up to C7FFFh), missing 2Eh/0Ah read-backs, programs loaded over each other. Found in the ROM: a word OUT to 3D4h loses data <= 18h (second FIFO entry re-classified by value at 4C82); whether real hardware avoids this is open.

Extended-mode checkpoint (spec 5.11): `check_modes.py`, 37 checks, all pass. For the five Table A-2 monitors the ROM selects the App. E geometries (132x25/132x44, 640x480, 752x410, 800x560, 800x600, 640x462) only where Table 1 allows them. A dot-clock rule fitted on two rows (48.771 and 54.000 MHz board oscillators, sequencer 1 bit 7 = divide by 2) reproduces the manual's App. F sync rates for the other rows. 800x560/600 use CRTC 17h bit 2, not interlace. One more stub defect was fixed (2Eh/0Ah read-backs only active with `--trap`), which withdrew the earlier "03h b4 = graphics" reading. `run_checks.sh` now runs 64 checks (10 + 17 + 37), all passing from a clean work directory. Earlier checkpoints said 18 directed checks and 28 in total; the scripts print 17 and 27.

## Reproducing the research

Download the manual from the archive.org link in the [README](../README.md), check its SHA-256, and extract text with any PDF tool. Table OCR is imperfect (the monitor switch table's composite and Compaq rows are ambiguous); re-read those rows from the page image.


## RTL checkpoint: ati_egaw_gate (spec 5.12)

Command: `sh scripts/run_all.sh`. Tools: Verilator 5.054, Yosys 0.72 with SymbiYosys, the repository's pinned versions, installed here from PyPI because the project image could not run in this sandbox. The PyPI Yosys build has no `yosys-abc`, so `run_formal.sh` used its k-induction fallback (smtbmc z3); the abc pdr task is configured but was not run.

| Step | Result |
| --- | --- |
| `verilator --lint-only -Wall` | clean |
| SymbiYosys prove (k-induction, depth 12) | PASS, all assertions |
| SymbiYosys cover | 5/5 reached |
| Yosys `synth -flatten`, `check -assert` | 1555 cells, 388 flip-flops, no latches |
| ROM/software checks with `--card rtl` | 64/64 pass (10 SoftSense, 17 directed, 37 modes) |
| Stub vs RTL event log, boot + modes 3/7/4 | identical, 1577 events |
| RTL mutation: trap enable on 00h bit 2 | caught, 6 failures |
| RTL mutation: port code without bit 4 | caught, 38 failures |

Limits: the expected values come from the ROM, the manual and IBM/Hercules behaviour, and the trap rule itself is an assumption (A8), so a pass shows the RTL implements the behaviour the ROM needs, not that it matches the real gate array. Frame output is not checked: there is no EGA core, video memory or scan converter yet.


## Full-card checkpoint: ati_ega_wonder (spec 5.13)

| Step | Result |
| --- | --- |
| Lint, card top with the IBM EGA model | clean |
| Yosys, card top (planes and ROMs black-boxed) | 6152 cells, 1247 flip-flops, no latches |
| `check_frames.py` on the full card | 10/10 pass: mode 3 text and mode 10h planar frames pixel-exact; a CGA program's frame equals the BIOS mode 3 frame; SW8 OFF loses vertical sync; word-OUT start-address cases E/F as predicted |
| Mutation: trapped writes reach the EGA | caught by E (213828 dots differ) |
| The 64 ROM/software checks with `EGAW_CARD=full` (EGA reads, retrace and NMI from the full RTL card) | 64/64 pass |

Finding: SW8 is Input Status 0 bit 3 (A15); with the IBM EGA's pull-up value the ROM disables SoftSense, which the stub had hidden by returning 0.

Not checked: extended modes on screen (no 48.771/54 MHz clock generator), monitor conversion, ROM reads through the card.
