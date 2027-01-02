# Sun SPARC (32-bit V7/V8) family

Canonical issue: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642). One family folder; one native sub-issue and member folder per identified physical chip.

| Chip | ISA | Member issue | Implementation / sourced history |
| --- | --- | --- | --- |
| Fujitsu MB86900 (Sun-4) | SPARC V7 | [#646](https://github.com/hevangel/ai_hw_engineer/issues/646) | [mb86900](mb86900/README.md) |
| microSPARC (TI TMS390S10) | SPARC V8 | [#651](https://github.com/hevangel/ai_hw_engineer/issues/651) | [tms390s10](tms390s10/README.md) |
| SuperSPARC (TI TMS390Z50) | SPARC V8 | [#654](https://github.com/hevangel/ai_hw_engineer/issues/654) | Planned |
| Ross hyperSPARC (RT620/RT625) | SPARC V8 | [#657](https://github.com/hevangel/ai_hw_engineer/issues/657) | [rt620_rt625](rt620_rt625/README.md) |
| SuperSPARC (TI TMS390Z50) | SPARC V8 | [#654](https://github.com/hevangel/ai_hw_engineer/issues/654) | [tms390z50](tms390z50/README.md) |
| Ross hyperSPARC (RT620/RT625) | SPARC V8 | [#657](https://github.com/hevangel/ai_hw_engineer/issues/657) | Planned |
| microSPARC-II (Fujitsu MB86904 / STP1012) | SPARC V8 | [#715](https://github.com/hevangel/ai_hw_engineer/issues/715) | Planned |
| SuperSPARC-II (TI TMS390Z55) | SPARC V8 | [#716](https://github.com/hevangel/ai_hw_engineer/issues/716) | Planned |

## Primary-source bibliography

- Sun Microsystems, *The SPARC Architecture Manual, Version 7* (1987).
- SPARC International, *The SPARC Architecture Manual, Version 8* (Prentice Hall, 1992; ISBN 0-13-825001-4) — [PDF copy (LSU)](https://www.ece.lsu.edu/ee4720/sam.pdf), [PDF copy (research.swtch.com)](https://research.swtch.com/sparcv8.pdf). Lists `Fujitsu-MB86900/1A & LSIL-L64801` with `PSR.impl = 0` and `PSR.ver = 0,1`, and defines the SPARC V8 Reference MMU (Appendix H).
- M. Namjoo, A. Agrawal, D. Clark Jackson, L. Quach, "CMOS Gate Array Implementation of the SPARC Architecture," *COMPCON Spring '88*, IEEE (1988).
- L. Quach, R. Chueh, "CMOS Gate Array Implementation of SPARC," *COMPCON Spring '88*, IEEE (1988).
- M. Namjoo, "SPARC implementations: ASIC vs. custom design," *Proc. 22nd Annual Hawaii International Conference on System Sciences* (1989).
- Ross Technology, *hyperSPARC: The Next-Generation SPARC* (`hyper.pdf`, [Bitsavers](http://ftpmirror.your.org/pub/misc/bitsavers/components/rossTechnology/Ross_SPARC/hyper.pdf)) and *hyperSPARC Modules* (Hot Chips IV, 1992).
- Linux kernel, `arch/sparc/include/asm/tsunami.h` (Tsunami/microSPARC-I SRMMU MCR bit layout and cache flash-clear ASIs `0x36`/`0x37`), `arch/sparc/include/asm/ross.h` (hyperSPARC `MCR` bits incl. `BM`/`MID` and `%iccr`/`%asr31` `FTD`/`ICE`), and `arch/sparc/kernel/cpu.c` (`PSR.impl = 1/4`, `PSR.ver = 0xE/0xF/1`).
- NetBSD kernel, `sys/arch/sparc/sparc/cpu.c` (`module_ms1`, `module_hypersparc`, `RT620/625` `mmu_impl=1, mmu_ver=7`) and `sys/arch/sparc/include/ctlreg.h` (`ASI_HICACHECLR = 0x31`, `SRMMU_AFSR`/`AFAR` at `0x500`/`0x600`, `HYPERSPARC_ASRNUM_ICCR = 31`).
- QEMU, `target/sparc/cpu.c` (`TI-MicroSparc-I`: `iu_version = 0x41000000`, `fpu_version = 4 << 17`, `mmu_version = 0x41000000`, `mmu_ctpr_mask = 0x007ffff0`, `mmu_cxr_mask = 0x0000003f`, `mmu_sfsr_mask = 0x00016fff`, `mmu_trcr_mask = 0x0000003f`, `nwindows = 7`), `target/sparc/mmu_helper.c`, `target/sparc/helper.c`.
- G. Blanck, S. Krueger, "The SuperSPARC Microprocessor," *Digest of Papers COMPCON Spring '92*, pp. 136–141, IEEE (Feb. 1992).
- F. Abu-Nofal et al., "A Three-Million-Transistor Microprocessor," *1992 IEEE International Solid-State Circuits Conference (ISSCC)* (Feb. 1992).
- Linux kernel, `arch/sparc/include/asm/tsunami.h` (Tsunami/microSPARC-I SRMMU MCR bit layout and cache flash-clear ASIs `0x36`/`0x37`), `arch/sparc/include/asm/viking.h` (Viking/SuperSPARC SRMMU `MCR` bits incl. `BM`/`MBM`, `VIKING_ACTION_MIX`), `arch/sparc/include/uapi/asm/asi.h`, and `arch/sparc/kernel/cpu.c` (`PSR.impl = 4`, `PSR.ver = 0/1`, `FSR.ver = 0/4`, `STP1010TAB-50`).
- NetBSD kernel, `sys/arch/sparc/sparc/cpu.c` (`module_ms1`, `module_viking`, `viking_hotfix`, `getcacheinfo_sun4d`, no async fault registers).
- QEMU, `target/sparc/cpu.c` (`TI-MicroSparc-I`: `nwindows = 7`, 64 contexts; `TI-SuperSparc-50`: `iu_version = 0x40000000`, `fpu_version = 0`, `mmu_version = 0x01000800`, `mmu_bm = 0x00002000`, `mmu_ctpr_mask = 0xffffffc0`, `mmu_cxr_mask = 0x0000ffff`, `mmu_sfsr_mask = 0xffffffff`, `mmu_trcr_mask = 0xffffffff`, `nwindows = 8`), `target/sparc/mmu_helper.c`, `target/sparc/ldst_helper.c` (`ASI 0x38`/`0x39`/`0x49`–`0x4C`), `target/sparc/helper.c`.

Historical dates, source qualifications, package/voltage/bus distinctions, and verification limits remain in member READMEs and the [design index](../README.md). A family grouping does not imply pin compatibility or common motherboard use.
