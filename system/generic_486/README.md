# Generic 486 · Socket 3

The [Intel 486 family](https://en.wikipedia.org/wiki/I486) debuted in **1989**.
The on-chip cache and pipelined core reduced the need to fetch every instruction over the external bus. DX chips integrated floating-point hardware.

The Socket 3 board accepts the pipelined [Intel DX](../../design/intel_80486dx/),
[Intel SX](../../design/intel_i486/intel_80486sx/), [AMD Am486DX](../../design/amd_am486/amd_am486dx/)
and [Cyrix Cx486DX](../../design/cyrix_cx486/cyrix_cx486dx/). The last
three wrap the shared 486 reference logic.

## Run the RTL board

Use Linux, Bash, GNU make, a C++ compiler, GNU x86 binutils, Python 3.10+
and Verilator (tested with 5.032). From the repository root run

```sh
sh system/generic_486/scripts/run_system.sh --rtl
```

The first start compiles the CPU models. Open the URL printed by the
server. Choose the CPU and ISA cards with power off. The diagnostic reads
the reset signature, tests RAM and arithmetic, checks the 8255 parallel
loopback and probes AdLib status. The [board](../_socket_pc/rtl/socket_pc.sv)
connects the CPU to the repository's Intel 8255 and Yamaha YM3812-based
AdLib designs. The host supplies memory and displays the text at B8000h.
The simulation advances in batches on display, keyboard and capture requests.

## Web interface and waveform

![Cyrix Cx486DX running the RTL diagnostic](assets/rtl.jpg)

Select **Repository RTL**, **Cyrix Cx486DX**, **AdLib** and **8255 loopback**.
Power on and type `hello`. Reset DX should read `0x041A`. **Save 256 clocks**
downloads the next 256 board cycles as VCD. Open the file in a waveform
viewer and find a valid I/O read at port 64h. The screenshot shows the
text console. The trace is viewed separately.

The monitor accepts letters, digits, space and Enter. It runs from ROM
without a BIOS, disk, VGA controller or external interrupts. Sound output
is muted. Switch engines while off for floppy boot and other card models.

## QEMU alternative

![Generic 486 running the CPUID and keyboard diagnostic](assets/web-interface.jpg)

Select **Intel 486DX2**, **Cirrus Logic GD54xx**, **Sound Blaster 16** and **Empty** for
the network slot. Power on, wait for the keyboard test, click the display
and type `hello`. The screen shows guest output. QEMU mode has no waveform.

### Launch QEMU

On Linux install Python 3.10+, GNU binutils for x86, QEMU system x86 with
its standard device modules and SeaBIOS. The tested QEMU version is 10.0.13.
From the repository root run

```sh
sh system/generic_486/scripts/run_system.sh
```

Open [the front panel](http://127.0.0.1:8486/). Set `PORT` to override
the port. Choose hardware while off. Reset reboots the current configuration.
Power off ends the guest and discards RAM. Each server hosts one shared PC.

The default [diagnostic](../_socket_pc/probe.S) builds locally. To boot your
own trusted raw floppy instead, append `--floppy /path/to/disk.img`.
The drive is read-only. Keyboard support covers letters without modifiers,
digits, space, arrows, Enter, Escape, Backspace and F1–F12.

## Verification and boundaries

```sh
(cd system/_socket_pc && ./build_rtl.sh && python3 -m unittest)
```

QEMU profiles approximate CPUID identity and selected features using QEMU's x86
cores. They do not reproduce vendor-specific internals, exact clock rates or
electrical compatibility. The [catalog](../_socket_pc/server.py) filters
CPUs by socket and cards by bus. To add a compatible model, register its
socket and QEMU CPU options in `CPUS` or its bus and QEMU device in `CARDS`,
then run the tests. Each slot accepts one device. VGA is required. Sound is
muted and Ethernet has no network peer.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
