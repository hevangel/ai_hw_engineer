# ATI VGA Wonder (1988)

Member issue: [#518](https://github.com/hevangel/ai_hw_engineer/issues/518), under the [ATI family](../README.md).

**Status: 18800 RTL complete against the recovered specification, with [stated gaps](spec/spec.md#6-gaps).** ATI's DOS utilities run on it in simulation; it has not been compared with a real card and no Windows software has been run. The VGAWonder+ (28800) is a separate card.

## What it is

An ISA VGA card built on the ATI 18800 gate array, with 256 KB or 512 KB of DRAM. It is register compatible with VGA and also runs EGA, CGA, MDA and Hercules software. It adds 132-column text, 800x600 and 1024x768 graphics and packed 256-colour modes. A 93C46 serial EEPROM replaces configuration switches.

## Why it matters

It was ATI's first Super VGA-compatible card (DOS Days), following the [EGA Wonder](../ega_wonder/README.md), and the start of the VGA Wonder line.

## First introduced

**1988.** The Operation Manual is the 1st edition of July 1988 and the BIOS V3-1.02 is dated 11 November 1988. The month of first shipment is not established.

## Sources

| Source | Notes |
| --- | --- |
| [VGA Wonder Operation Manual, 1st ed., July 1988](https://dosdays.co.uk/media/ati/VGA%20Wonder/VGA%20Wonder%20Operation%20Manual%20(1st%20Edition,%20July%201988).pdf) | Primary |
| BIOS V3-1.02, `VGA_Wonder_V3-1.02.bin` from the [86Box ROM set](https://github.com/86Box/roms) at commit `62ec4d09` | Original firmware, third-party dump |
| [DOS Days: ATI VGA Wonder](https://dosdays.co.uk/topics/Manufacturers/ati/ati_vga_wonder.php) | Secondary: chips, board, history |
| [86Box `vid_ati18800.c`](https://github.com/86Box/86Box/blob/eb902076448ee7372cf5296cfc491dd19935c5af/src/video/vid_ati18800.c) (GPL-2.0) | Behaviour reference only; read, not copied |
| [vgadoc ATI.TXT](https://pdos.csail.mit.edu/6.828/2018/readings/hardware/vgadoc/ATI.TXT) | Secondary register reference |

## Documents

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Status report](report/final_report.md)

## Reproduce

`sh scripts/run_all.sh` runs everything (Verilator, Yosys, SymbiYosys, Python with `unicorn==2.1.4` and `capstone`). Individual steps:

```sh
python3 scripts/get_inputs.py work
python3 scripts/check_modes.py work/inputs/vgawonder_v3.bin
python3 scripts/trace_rom.py work/inputs/vgawonder_v3.bin --word 4=1300 --word 8=5000 54 63 65
```
