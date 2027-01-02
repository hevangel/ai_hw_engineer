# AMD K6 family

The K6 (1997) replaced the K5 with an unrelated core. AMD bought NexGen and gave
that company's Nx686 design a Pentium bus, MMX and larger caches.
[Microprocessor Report 10-14, 28 October 1996](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/101406.PDF)

| CPUID model | Part | Difference | Issue | State |
| --- | --- | --- | --- | --- |
| 6 | K6, 0.35 micron | Base | [#426](https://github.com/hevangel/ai_hw_engineer/issues/426) | Decoder, integer core, caches, bus unit, microcode with all integer instructions and modes, SMM, debugging, x87, MMX, branch prediction, self-test, boundary scan, clock control and the top module done; runs Doom and Quake, see [amd_k6](amd_k6/) |
| 7 | K6, 0.25 micron | EFER and STAR registers, SYSCALL and SYSRET | #426 | Done, `MODEL` 7 in [amd_k6](amd_k6/) |
| 8 | K6-2 | 3DNow!, second MMX pipe, 100-MHz bus | [#427](https://github.com/hevangel/ai_hw_engineer/issues/427) | Done, both kinds of stepping, see [amd_k6_2](amd_k6_2/) |
| 9 | K6-III | K6-2 with a 256-Kbyte L2 cache on the die | [#428](https://github.com/hevangel/ai_hw_engineer/issues/428) | Not started |

The K6-2 shares the core's files in `amd_k6/src`; their parameter `GEN` is 0 for the K6.

Model numbers and differences: AMD 21329L p. 2, data sheet 20695H ch. 23 and 24.

[Family tracker #394](https://github.com/hevangel/ai_hw_engineer/issues/394)
