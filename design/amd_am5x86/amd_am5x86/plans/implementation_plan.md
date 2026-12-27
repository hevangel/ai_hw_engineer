# Implementation plan

Tracker: [family #381](https://github.com/hevangel/ai_hw_engineer/issues/381),
[chip #407](https://github.com/hevangel/ai_hw_engineer/issues/407).

| Block | File | Clock |
| --- | --- | --- |
| Ratio control and bus phase | `src/amd_am5x86_clock.sv` | CLK, core |
| Pins, straps, input registers | `src/amd_am5x86.sv` | core, at CLK edges |
| Bus sequencer, snoop sampling | `src/amd_am5x86_bus.sv` | core, at CLK edges |
| MESI controller, copy-back and write-back buffers, TR3-TR5 | `src/amd_am5x86_cache_controller.sv` | core |
| 16 KB array | `src/amd_am5x86_cache.sv` | core |
| Core, x87 link, split accesses | `src/amd_am5x86_unit.sv` | core |

The integer core and x87 are the shared 386/486 implementations. SMM, CPUID,
SRESET, Stop Grant and FLUSH# handling are in `intel_80386_core` behind the
parameter `I486_ENHANCED`, which is off for every other chip.

Order of work: shared-core additions, array and controller, bus unit,
coherence test, pin-level test, clock multiplier, formal checks, synthesis,
Linux boot, regressions of the 386 and 486 designs.
