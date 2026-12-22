# ATI EGA Wonder (1987)

Member issue: [#517](https://github.com/hevangel/ai_hw_engineer/issues/517), under the [ATI family](../README.md).

**Status: research and planning only. There is no RTL, testbench or verification result in this folder, and none is claimed.**

## What it is

The EGA Wonder is an 8-bit ISA display card. It implements the IBM EGA register set in hardware and, with DIP switch 8 on, also IBM CGA, IBM MDA and Hercules. It adds 132-column text, and 640x480, 752x410 and 800x560 16-colour graphics on MultiSync monitors. Hardware scan conversion lets every software standard show on an EGA, MultiSync, RGB, 25 kHz, TTL monochrome or composite monitor. It carries 256 KB of video memory. ATI's manual attributes this to "CMOS VLSI gate array" technology.

## Why it matters

It extended the Graphics Solution idea (one card emulating every earlier PC display standard) to EGA, and it was ATI's first EGA product. ATI's later VGA Wonder line followed it.

## First introduced

**1987**. Wikipedia's ATI article says ATI introduced the EGA Wonder and VGA Wonder lines in 1987. A VCF Forums thread lists "ATi EGA Wonder (March 1987)". The only primary evidence read so far is the 1987 copyright and the January 1988 edition of the manual, so the month is unconfirmed.

## Sources read

| Source | Used for |
| --- | --- |
| [EGA Wonder Operation Manual, Edition 2.3, January 1988](https://archive.org/details/ati-ega-wonder) (OEM version; PDF SHA-256 `da50853bb220a99f3d3fba9dfcc05df175f1b005ce17a21c6c7eca309b7db034`) | Features, switch and jumper tables, BIOS mode list, specifications |
| [EGA Wonder 800+ Operation Manual, 1st Edition, April 1989](https://openpants.org/mirrors/www.minuszerodegrees.net/manuals/EGA%20Wonder%20800%2B%20Operation%20Manual%20(1st%20Edition,%20April%201989).pdf) | Located only; not yet read. Different product (800+) |
| [vgadoc ATI.TXT](https://pdos.csail.mit.edu/6.828/2018/readings/hardware/vgadoc/ATI.TXT) (secondary) | Chip naming (18800 family), BIOS signature `22` = EGA Wonder, modes 51h/52h |
| [The Retro Web, ATI EGAWONDER](https://theretroweb.com/expansioncards/s/ati-egawonder) (secondary) | Card lists ATI 18800 and a "16890" part; 256 KB DRAM; FCC ID EXM5RSEGA0 |

## Documents

- [Specification and source ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Status report](report/final_report.md)
