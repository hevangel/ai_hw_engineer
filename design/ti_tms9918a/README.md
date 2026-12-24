# TI TMS9918A Video Display Processor

**First introduced: 1981 (the "A" revision).** The TMS9918 family appeared in
1979 with the TI-99/4; the TMS9918A, which added the bitmap Graphics II mode,
arrived with the TI-99/4A in June 1981
([TMS9918 history](https://en.wikipedia.org/wiki/TMS9918),
[TI-99/4A](https://en.wikipedia.org/wiki/TI-99/4A)). Both dates come from
secondary sources; no TI announcement for the chip itself was located.

One chip gave a microprocessor a 256×192 colour picture, 32 hardware sprites
and its own 16 KiB of video RAM behind a two-register port. It drove the
TI-99/4A, ColecoVision, MSX and Sega SG-1000, and Sega's later video chips
grew out of it.

**Status:** all four documented modes, sprites, status flags and the CPU port
are implemented as a functional, pixel-timed model. Rendering is checked
against MAME in the [SG-1000 system](../../system/sega_sg_1000/); slot-level
VRAM timing, analog video and undocumented mode combinations are not modelled.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)

```sh
sh design/ti_tms9918a/scripts/run_all.sh
```
