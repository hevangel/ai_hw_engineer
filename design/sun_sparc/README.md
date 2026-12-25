# Sun SPARC (32-bit V7/V8) family

Canonical issue: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642). One family folder; one native sub-issue and member folder per identified physical chip.

| Chip | ISA | Member issue | Implementation / sourced history |
| --- | --- | --- | --- |
| Fujitsu MB86900 (Sun-4) | SPARC V7 | [#646](https://github.com/hevangel/ai_hw_engineer/issues/646) | [mb86900](mb86900/README.md) |
| microSPARC (TI TMS390S10) | SPARC V8 | [#651](https://github.com/hevangel/ai_hw_engineer/issues/651) | Planned |
| SuperSPARC (TI TMS390Z50) | SPARC V8 | [#654](https://github.com/hevangel/ai_hw_engineer/issues/654) | Planned |
| Ross hyperSPARC (RT620/RT625) | SPARC V8 | [#657](https://github.com/hevangel/ai_hw_engineer/issues/657) | Planned |

## Primary-source bibliography

- Sun Microsystems, *The SPARC Architecture Manual, Version 7* (1987).
- SPARC International, *The SPARC Architecture Manual, Version 8* (Prentice Hall, 1992; ISBN 0-13-825001-4) — [PDF copy (LSU)](https://www.ece.lsu.edu/ee4720/sam.pdf), [PDF copy (research.swtch.com)](https://research.swtch.com/sparcv8.pdf). Lists `Fujitsu-MB86900/1A & LSIL-L64801` with `PSR.impl = 0` and `PSR.ver = 0,1`.
- M. Namjoo, A. Agrawal, D. Clark Jackson, L. Quach, "CMOS Gate Array Implementation of the SPARC Architecture," *COMPCON Spring '88*, IEEE (1988).
- L. Quach, R. Chueh, "CMOS Gate Array Implementation of SPARC," *COMPCON Spring '88*, IEEE (1988).
- M. Namjoo, "SPARC implementations: ASIC vs. custom design," *Proc. 22nd Annual Hawaii International Conference on System Sciences* (1989).

Historical dates, source qualifications, package/voltage/bus distinctions, and verification limits remain in member READMEs and the [design index](../README.md). A family grouping does not imply pin compatibility or common motherboard use.
