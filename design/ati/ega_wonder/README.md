# ATI EGA Wonder (1987)

Member issue: [#517](https://github.com/hevangel/ai_hw_engineer/issues/517), under the [ATI family](../README.md).

**Status: full card in RTL (ATI gate array + IBM EGA model + ATI ROM); standard-mode frames verified; extended clocks and monitor conversion not started.** Earlier status: research and specification only. The ATI register interface is recovered for the 800+ (from ATI's utilities) and for the 1987 board (from BIOS v4.03, including a run of the SoftSense trap handler); there is no RTL, testbench or verification result in this folder, and none is claimed.**

## What it is

The EGA Wonder is an 8-bit ISA display card. It implements the IBM EGA register set in hardware and, with DIP switch 8 on, also IBM CGA, IBM MDA and Hercules. It adds 132-column text, and 640x480, 752x410 and 800x560 16-colour graphics on MultiSync monitors. Hardware scan conversion lets every software standard show on an EGA, MultiSync, RGB, 25 kHz, TTL monochrome or composite monitor. It carries 256 KB of video memory. ATI's manual attributes this to "CMOS VLSI gate array" technology.

## Why it matters

It extended the Graphics Solution idea (one card emulating every earlier PC display standard) to EGA, and it was ATI's first EGA product. ATI's later VGA Wonder line followed it.

## First introduced

**1987**. Wikipedia's ATI article says ATI introduced the EGA Wonder and VGA Wonder lines in 1987. A VCF Forums thread lists "ATi EGA Wonder (March 1987)". DOS Days says "late 1986" for release. The only primary evidence read so far is the 1987 copyright and the January 1988 edition of the manual, so the month is unconfirmed.

## Sources read

| Source | Used for |
| --- | --- |
| [EGA Wonder Operation Manual, Edition 2.3, January 1988](https://archive.org/details/ati-ega-wonder) (OEM version; PDF SHA-256 `da50853bb220a99f3d3fba9dfcc05df175f1b005ce17a21c6c7eca309b7db034`) | Features, switch and jumper tables, BIOS mode list, specifications |
| [EGA Wonder 800+ Operation Manual, 1st Edition, April 1989](https://openpants.org/mirrors/www.minuszerodegrees.net/manuals/EGA%20Wonder%20800%2B%20Operation%20Manual%20(1st%20Edition,%20April%201989).pdf) | Located only; not yet read. Different product (800+) |
| [ATI EGA Wonder 800+ install disks v1.01](https://archive.org/details/ati-ega-wonder) (`800pd1.zip`, `800pd2.zip`; ECONFIG, ESETUP, ATI-INFO, ETEST dated April 1989) | Traced on an 8086 emulator to recover the 1CEh/1CFh register interface; see spec section 5. Copyrighted, fetched by `scripts/get_inputs.py` into ignored `work/` |
| [DOS Days: ATI EGA Wonder (1987)](https://dosdays.co.uk/topics/Manufacturers/ati/ati_ega_wonder.php) | Board photo (rev 1, P/N 16892), BIOS ROM v4.03 dump, `SMS.COM` v2.07, chipset and revision list. Secondary page; its files are the first original-board artifacts |
| [vgadoc ATI.TXT](https://pdos.csail.mit.edu/6.828/2018/readings/hardware/vgadoc/ATI.TXT) (secondary) | Chip naming (18800 family), BIOS signature `22` = EGA Wonder, modes 51h/52h |
| [The Retro Web, ATI EGAWONDER](https://theretroweb.com/expansioncards/s/ati-egawonder) (secondary) | Card lists ATI 18800 and a "16890" part; 256 KB DRAM; FCC ID EXM5RSEGA0 |

## Documents

- [Specification and source ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Status report](report/final_report.md)

## RTL

`src/ati_egaw_gate.sv` is the ATI gate array: register file at 2C8h/2C9h, EGA index snoops, SoftSense trap FIFO and NMI (spec 5.12). `src/ati_ega_wonder.sv` is the card: the gate array, the IBM EGA model from `design/ibm_ega` and the ATI ROM (spec 5.13). `scripts/run_all.sh` runs lint, formal, synthesis, builds the Verilator co-simulation libraries, runs all ROM/software checks with the gate-array RTL as the card and the frame checks on the full card. It needs Verilator, Yosys and SymbiYosys on `PATH` (the project image), Info-ZIP `unzip` and Python with `unicorn==2.1.4`.

```sh
sh scripts/run_all.sh
```

## Reproduce the register recovery

```sh
sh scripts/run_checks.sh                        # everything below, 64 checks; exits nonzero on failure
python3 scripts/get_inputs.py work              # needs Info-ZIP unzip
uv run scripts/rmw.py work/inputs/800ROOT/ECONFIG.COM "MASK BA FF 40" CE80 CGA MDA
uv run scripts/rom_run.py work/inputs/rom403.bin --dips 9 --mode 3   # 1987 BIOS init + mode set on a stub PC
uv run scripts/ati_modes.py work/inputs/rom403.bin 9              # ATI 2C8h registers per BIOS mode
uv run scripts/rom_sites.py work/inputs/rom403.bin                # every 2C8h helper call site
python3 ../graphics_solution/scripts/get_inputs.py work/gs        # ATI GSDEMO1.COM (Graphics Solution disk)
uv run scripts/check_softsense.py work/inputs/rom403.bin work/gs/inputs/ati_disk/GSDEMO1.COM work/softsense.log work/inputs/sms/SMS.COM
uv run scripts/check_directed.py work/inputs/rom403.bin work/directed
uv run scripts/check_modes.py work/inputs/rom403.bin   # extended modes per monitor vs the manual
uv run scripts/trace_io.py work/inputs/800ROOT/ATI-INFO.COM --inval 1cf=00 --keys 'x\x1b\x1b\x1b'
```

(`rmw.py` calls `trace_io.py` and `check_softsense.py` calls `rom_run.py`; both need `unicorn==2.1.4`. `check_softsense.py` exits nonzero on any failed check.)
