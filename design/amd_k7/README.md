# AMD Athlon (K7) family

The Athlon (1999) is AMD's seventh x86 generation: a new core designed in Austin and Sunnyvale, with three complete
decoders, a 72-entry reorder buffer, a fully pipelined floating-point unit and the point-to-point bus of Digital's
Alpha 21264 ([*Microprocessor Report*, 26 October 1998](https://www.cecs.uci.edu/~papers/mpr/MPR/19981026/121401.pdf)).

The codenames in the issues are not in the AMD documents used here, which number the models. They are matched below through secondary sources.

| CPUID model | Codename | Process, core voltage | L2 cache | Speeds in the data sheet | Issue | State |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Argon | 0.25 micron, 1.6 V | 512 KB on the module, tags on the die | 500 to 700 MHz | [#429](https://github.com/hevangel/ai_hw_engineer/issues/429) | [In progress](amd_athlon_argon/): fetch, decoders, integer core, load/store unit, L1 and L2 caches, TLBs, memory types, write combining, system bus, the integer microcode, protected mode, interrupts, debugging, SMM, MSRs and LOCK done, step 7 of 12 |
| 2 | Pluto; Orion for the fastest | 0.18 micron, 1.6 to 1.8 V | As Model 1 | 550 MHz to 1 GHz | [#430](https://github.com/hevangel/ai_hw_engineer/issues/430) | Not started |
| 4 | Thunderbird | 0.18 micron, 1.7 or 1.75 V | 256 KB on the die, 16-way, exclusive | 650 MHz to 1 GHz (module) | [#431](https://github.com/hevangel/ai_hw_engineer/issues/431) | Not started |

What separates the models, from AMD:

- Model 1 has no APIC pins; the others have PICCLK and PICD[1:0]# (data sheet 21016M p. 9).
- Model 1 names itself "AMD-K7(tm) Processor" in fixed text; from Model 2 on the name is "AMD Athlon(tm) Processor"
  and can be changed through MSRs (recognition note 20734 rev. 3.13, ch. 2 and table 6).
- L2: optimization guide 22007J p. 215. Models: 21016M ch. 1 and tables 20 to 22.

Boundaries that still need work when their turn comes:

- Codenames: Model 1 is Argon in the
  [sandpile.org page of 1999](https://datasheets.chipdb.org/AMD/Amd-NexGen/Athlon/sandpile.org/k7.htm). For Model 2,
  secondary sources disagree whether the name Orion starts at 900 MHz or at 1 GHz, and
  [collectors are unsure too](https://www.cpu-world.com/forum/viewtopic.php?p=10694). Both are the same CPUID model.
- Thunderbird was also sold in a pin-grid package for Socket A. #431 has to say which package it covers.
- Model 3 (Duron, "Spitfire") and Models 6 and later are not in the issues.

[Family tracker #395](https://github.com/hevangel/ai_hw_engineer/issues/395)
