# ATI VGA Wonder+ (1990)

Member issue: [#758](https://github.com/hevangel/ai_hw_engineer/issues/758), under the [ATI family](../README.md).

**Status: RTL for a 28800-5 card with 1 MB and the VGA Charger BIOS, checked in simulation, including ATI's DOS utilities, with [stated gaps](spec/spec.md#5-gaps).** The 1990 product's own firmware was not found.

## What it is

An ISA Super VGA card built on the ATI 28800, ATI's second-generation VGA chip. It follows the 18800 [VGA Wonder](../vga_wonder/README.md) and addresses up to 1 MB of video memory.

## First introduced

**1990** (DOS Days, citing InfoWorld of June 1990).

## Sources

| Source | Notes |
| --- | --- |
| [DOS Days: VGA Wonder+](https://dosdays.co.uk/topics/Manufacturers/ati/ati_vga_wonder+.php) and [VGA Wonder XL](https://dosdays.co.uk/topics/Manufacturers/ati/ati_vga_wonder_xl.php) | Secondary: chips, boards, dates |
| [vgadoc ATI.TXT](https://pdos.csail.mit.edu/6.828/2018/readings/hardware/vgadoc/ATI.TXT) | Secondary register reference |
| Three BIOS images in the [86Box ROM set](https://github.com/86Box/roms) at commit `62ec4d09`, `video/ati28800/` | Original firmware, third-party dumps |
| [86Box `vid_ati28800.c`](https://github.com/86Box/86Box/blob/eb902076448ee7372cf5296cfc491dd19935c5af/src/video/vid_ati28800.c) (GPL-2.0) | Behaviour reference only; read, not copied |
| [ATI DOS utility disk](https://dosdays.co.uk/media/drivers/graphics/ATI/ativtool.zip), README with ATI Technical Note 079 (1994) | ATI's own list of memory needs per mode and of modes 55h and 65h |

## Documents

- [Specification](spec/spec.md)
- [Plan](plans/implementation_plan.md)
- [Status report](report/final_report.md)

## Reproduce

`sh scripts/run_all.sh` (Verilator, Yosys, SymbiYosys, Python with `unicorn==2.1.4`). The surveys are separate:

```sh
python3 scripts/get_inputs.py work
python3 scripts/query_modes.py work
python3 scripts/sweep_modes.py work
```
