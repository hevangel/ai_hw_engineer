# 486 transaction reference model

This functional reference uses a 386 execution state machine, a 387-style
internal interface and modeled 486 cache and bus transactions. Its operating
system and firmware results belong to this reference implementation. The
[pipelined Intel design](../intel_80486dx/) is tracked separately.

Intel's i486 combined a 32-bit x86 core, an on-chip floating-point unit and a unified 8 KiB cache. The [April 1989 Intel data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/i486_Data_Sheet_Apr89.pdf) dates the original i486 profile. The implementation targets the revised encodings and cache controls documented in Intel 240440-002, November 1989.

The model runs from the reset vector to HLT with the cache controller, shared x86 execution core and integrated x87 arithmetic. It provides a word-transaction top and a pin-facing wrapper with dynamic 8-, 16- and 32-bit transfers. A protected-mode test ROM exercises the four-way TLB, page attributes, write protection and scalar alignment faults. See the [specification](spec/spec.md), [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md) and [verification report](report/final_report.md).

Run `bash scripts/run_all.sh` from this directory with Verilator, Yosys, a C++ toolchain and GNU binutils.

To include the firmware smoke test, supply `I486_POST_ROM` as the absolute
path to the pinned 64 KiB Bochs legacy BIOS. The suite checks the image's
SHA-256 before use. The test runs through PIC initialization with modeled keyboard-controller and RTC responses. [Pinned BIOS image](https://raw.githubusercontent.com/bochs-emu/Bochs/21643e717a713369c246095d49a422fea3c6ed80/bochs/bios/BIOS-bochs-legacy)

Set `I486_VGA_ROM` to the absolute path to the pinned 32 KiB VGA BIOS
alongside `I486_POST_ROM` to extend the test through the system BIOS banner.
The test checks the option ROM entry, INT 10h installation, mode 3 setup
and the banner in VGA text memory. The suite also checks this ROM's
SHA-256. [Pinned VGA BIOS image](https://raw.githubusercontent.com/bochs-emu/Bochs/21643e717a713369c246095d49a422fea3c6ed80/bochs/bios/VGABIOS-lgpl/VGABIOS-lgpl-latest.bin)

For the disk and DOS regression, download the FreeDOS 1.4 LiteUSB archive
and extract `FD14LITE.img`. Supply its absolute path as `I486_DOS_DISK`
alongside both BIOS images. The suite requires Python 3 for this run.
It verifies the image's SHA-256 and prepares a temporary copy with a
minimal `FDCONFIG.SYS` and `FDAUTO.BAT`. The firmware, boot sectors,
FreeDOS kernel, and FreeCOM binaries come from the pinned upstream
images. [FreeDOS 1.4 LiteUSB archive](https://download.freedos.org/1.4/FD14-LiteUSB.zip)

Run the shared [Linux 1.2.13 bring-up test](../../system/linux_1_2_13/README.md)
for the i386DX and this reference model.

For the Windows 3.1 standard-mode regression, set `I486_WINDOWS_DISK`
to the absolute path of the pinned PCjs Windows 3.1 demo disk JSON,
alongside the two Bochs ROM paths. The script converts the image into
a temporary ATA disk and prepares PC DOS to load HIMEM and run `WIN /S`.
The 486 word-transaction reference fixture and i386DX pin fixture check for
Program Manager window messages and writes to the VGA planar aperture.
[PCjs Windows 3.1 demo disk](https://harddisks.pcjs.org/pcx86/20mb/PCDOS330-WIN310-VGA.json)

## Browser front panel

![486 Reference Workbench with the completed reset trace and Windows 3.1 Program Manager](assets/front-panel-windows-31.jpg)

The browser capture shows the completed 41-instruction reset trace and the
Windows 3.1 Program Manager window during startup. The VGA frame was captured
at 640 × 480 after the first paint in the [standalone Intel i486DX boot
simulation](../intel_80486dx/README.md). On the page, select **Program Manager**
under **Boot results** to jump to the capture.

From this directory, run `bash scripts/run_front_panel.sh` with Verilator,
GNU binutils, a C++ toolchain, and Python 3. Open port 3000 in your local
browser. Use `--port` to select another port.

The script runs the existing reset diagnostics through the Verilated
486 reference transaction interface and serves the recorded RTL trace. The page
can replay, pause, step through, and scrub all 41 retired instructions.
Register values, flags, diagnostic memory, and bus transactions follow the
selected instruction. The boot results section summarizes the separate
FreeDOS, Linux 1.2.13, and Windows 3.1 regressions.

### Doom VGA

Set `I486_POST_ROM` and `I486_VGA_ROM` to the pinned ROMs above. Set
`I486_DOOM_DISK` to a bootable PC DOS disk image with 615 cylinders, four
heads, and 17 sectors per track. Install Doom 1.9 shareware on the disk and
set `AUTOEXEC.BAT` to launch `DOOM -warp 1 1 -nosound -nomouse -nojoy`.
The ROMs, DOS image, and game files are supplied separately.

From the repository root, start the standalone Intel i486DX simulation in
one terminal, then serve the workbench in another once `run.log` appears.

```sh
bash design/intel_80486dx/scripts/run_doom.sh /tmp/i486-doom
bash design/i486_reference/scripts/run_front_panel.sh --doom-run /tmp/i486-doom
```

Open the **Doom** section to view the captured VGA pages as the simulation
runs. The panel keeps the last frame after the run ends. The cycle budget
defaults to 600 million and can be set with `I486_DOOM_MAX_CYCLES`.
The console streams video only.
