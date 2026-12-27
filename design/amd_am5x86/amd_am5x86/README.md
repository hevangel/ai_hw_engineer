# AMD Am5x86 (AMD-X5-133)

AMD introduced the Am5x86 in **November 1995**: Microprocessor Report of
13 November 1995 reports the introduction of the 133 MHz part, then in
production, at $93.
[Microprocessor Report 9-15](https://www.cecs.uci.edu/~papers/mpr/MPR/MSB/0915msb.pdf)
Some later accounts put the announcement in September 1995, so the exact day
is not settled here. AMD's BIOS guide already documents the chip in August 1995.

It is a 486-class processor in a 486 socket, not a fifth-generation core. It
matters as the last widely sold step of the 486 line: a 0.35 µm die that runs
four times faster than a 33 MHz board, with twice the usual cache. The "P75"
rating claimed integer speed near a 75 MHz Pentium. It let owners of 486
systems delay a new motherboard.

What sets it apart from the original 486, and is implemented here:

- a 4x (or 3x) internal clock
- a 16 KB write-back cache with MESI states, snooping and burst write-back
- System Management Mode, Stop Grant, SRESET and CPUID

The [specification](spec/spec.md) has the full comparison, the assumptions and
the parts that are not modelled.

## Run

```sh
SKIP_SOFTWARE=1 design/amd_am5x86/amd_am5x86/scripts/run_all.sh
```

Without `SKIP_SOFTWARE`, set `LINUX12_BOOT_DISK` and `LINUX12_ROOT_DISK` as
described for the [Linux 1.2.13 boot](../../../system/linux_1_2_13/README.md).

### Doom and Quake

`scripts/run_games.sh` boots PC DOS 3.30 on a simulated PC around the chip's
pins (`tb/pc_board.cpp`: 16 MB, 8259A pair, 8254, VGA, ATA disk and a snooping
second bus master) and plays the built-in `demo1` of the shareware games. With
`qemu-system-i386` installed it compares every frame with QEMU's.

The inputs are downloaded separately and never committed. The scripts check
their SHA-256 values. Quake also needs the `lha` command.

```sh
mkdir -p work
curl -fL https://harddisks.pcjs.org/pcx86/20mb/PCDOS330-WIN310-VGA.json -o work/pcdos.json
curl -fL https://youfailit.net/pub/idgames/idstuff/doom/doom19s.zip -o work/doom19s.zip
curl -fL https://youfailit.net/pub/idgames/idstuff/quake/quake106.zip -o work/quake106.zip
export PCDOS_DISK=work/pcdos.json DOOM_ARCHIVE=work/doom19s.zip QUAKE_ARCHIVE=work/quake106.zip
export I486_POST_ROM=/path/to/BIOS-bochs-legacy I486_VGA_ROM=/path/to/VGABIOS-lgpl-latest.bin
scripts/run_games.sh doom work/doom
scripts/run_games.sh quake work/quake
```

This is slow: 0.15 to 0.3 million CLK per second of host time. Doom draws its
first frame after 250 million CLK (15 to 30 minutes) and Quake after 1,120
million (one to two hours). `GAME_FRAMES` sets the number of frames (default 30).

![Quake drawn by the RTL](report/assets/quake.png)

The two BIOS images are the ones pinned in the
[i486 reference](../../i486_reference/README.md). The Bochs BIOS leaves the
cache off, so the disks start a 15-byte program that turns it on, as the BIOS
of a real board does.

[Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) ·
[Formal plan](plans/formal_plan.md) ·
[Verification report](report/final_report.md) ·
[Chip tracker #407](https://github.com/hevangel/ai_hw_engineer/issues/407)

Sources: [AMD data sheet 19751C](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/datasheets/19751.pdf) ·
[AMD BIOS guide 19720C](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/application-notes/19720.pdf)
