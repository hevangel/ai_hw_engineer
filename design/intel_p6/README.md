# Intel P6 family

[Family tracker #393](https://github.com/hevangel/ai_hw_engineer/issues/393).
The P6 is Intel's first out-of-order x86 design. Its decoders translate x86
instructions into simple micro-ops, which execute when their operands are ready and retire
in program order.

| Member | Tracker | State |
|---|---|---|
| [Pentium Pro](pentium_pro/) | [#422](https://github.com/hevangel/ai_hw_engineer/issues/422) | [Transaction-level model ready for review](pentium_pro/report/chip_acceptance.md) |
| [Pentium II](pentium_ii/) | [#423](https://github.com/hevangel/ai_hw_engineer/issues/423) | SL264 identity, dual-issue MMX with queued loads and stores tested across faults and interrupts, SYSENTER/SYSEXIT, 16 KiB L1 caches, half-speed 512 KiB L2 and a 3.5:1 transaction bus |
| Celeron (P6) | [#424](https://github.com/hevangel/ai_hw_engineer/issues/424) | Not started |
| Pentium III | [#425](https://github.com/hevangel/ai_hw_engineer/issues/425) | Not started |
