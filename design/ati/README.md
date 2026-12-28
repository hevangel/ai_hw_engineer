# ATI Technologies graphics family

Canonical family issue: [#591](https://github.com/hevangel/ai_hw_engineer/issues/591). One family folder, with one native sub-issue and one member folder per card or chip.

| Card or chip | Member issue | Implementation / sourced history |
| --- | --- | --- |
| ATI Graphics Solution: CW16800-A (1985\*), CW16800-B Plus (1987), 18700 GS-SC (1988) | [#516](https://github.com/hevangel/ai_hw_engineer/issues/516) | [graphics_solution](graphics_solution/README.md): MDA/Hercules/CGA/Plantronics card with ATI 640x200x16 and 132-column text; one RTL module, `VARIANT` 0/1/2 selects the chip |
| ATI EGA Wonder (1987) | [#517](https://github.com/hevangel/ai_hw_engineer/issues/517) | [ega_wonder](ega_wonder/README.md): 1987 board (C&T EGA set + ATI gate array); full card in RTL (gate array + IBM EGA model + ATI ROM), frames verified in standard modes; extended clocks not yet modelled |
| ATI VGA Wonder (1988) | [#518](https://github.com/hevangel/ai_hw_engineer/issues/518) | [vga_wonder](vga_wonder/README.md): 18800 card in RTL around the IBM VGA core: 512 KB, packed 256-colour, 800x600, 1024x768 interlaced, CGA/Hercules graphics, bus mouse; ATI DOS utilities run; no Windows software |
| ATI VGA Wonder+ (1990) | [#758](https://github.com/hevangel/ai_hw_engineer/issues/758) | [vga_wonder_plus](vga_wonder_plus/README.md): 28800-5 card in RTL with 1 MB, banking, modes up to 1024x768x256, InPort mouse; ATI DOS utilities run; no Windows software |
| ATI Mach8 (Graphics Ultra) | [#519](https://github.com/hevangel/ai_hw_engineer/issues/519) | planned |
| ATI Mach32 (Graphics Ultra Pro) | [#520](https://github.com/hevangel/ai_hw_engineer/issues/520) | planned |
| ATI Mach64 | [#499](https://github.com/hevangel/ai_hw_engineer/issues/499) | planned |
| ATI 3D Rage / Rage II / Rage Pro | [#503](https://github.com/hevangel/ai_hw_engineer/issues/503) | planned |

\* Date per ATI's own 1988 diskette README; see the member README.

Later members can reuse parts of the Graphics Solution by linking to them
rather than copying: its 6845-compatible CRTC (`graphics_solution/src/ati_gs_crtc.sv`),
the frame-dump trace bench, the reference-model structure, and the 8086
DOS harness (`graphics_solution/scripts/run_dos.py`) that runs ATI's own
utilities against the RTL.

Historical dates, sources, verification evidence and limits are kept in the
member READMEs and in the [design index](../README.md).
