# Status report: ATI EGA Wonder

Date: research checkpoint. **No RTL, simulation, formal or synthesis has been run. No design behaviour is claimed.**

## Acceptance status for issue #517

| Criterion | Status |
| --- | --- |
| Exact sourced board/chip revision and register specification | **Partly advanced.** The ATI extended registers (1CEh/1CFh, indices B1-BD) are now recovered from ATI's 800+ utilities, spec section 5. Board/chip revision and the 1987 board's own registers are still unconfirmed. Earlier finding: Manual ed. 2.3 read in full; it gives BIOS calls, switches, jumpers and modes but no registers or chip name. Chip is ATI 18800 per secondary sources; the issue's "16800 / 18700" is not supported. See [spec](../spec/spec.md). |
| Specification, implementation plan, documented assumptions | **Partial.** Draft spec with ledger and plan written; spec marked not ready for RTL. |
| Synthesizable SV model, independent oracle, authentic DOS checks | Not started. |
| Reproducible verification report and limitations | Not started. |

## Reproducing the research

Download the manual from the archive.org link in the [README](../README.md), check its SHA-256, and extract text with any PDF tool. Table OCR is imperfect (the monitor switch table's composite and Compaq rows are ambiguous); re-read those rows from the page image.
