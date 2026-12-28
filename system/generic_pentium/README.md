# Generic Pentium · Socket 4 and Socket 7

The [Intel Pentium family](https://en.wikipedia.org/wiki/Pentium_(original)) debuted in **1993**.
Dual integer pipelines could issue some pairs of instructions together. Later MMX processors added packed integer operations.

The [P5](../../design/intel_pentium/p5/) has a 64-bit bus and a 273-pin
Socket 4 package. The [P54C and P55C](../../design/intel_pentium/) have
no implementation here yet. The Socket 7 alternatives use QEMU.

## Run the RTL board

Use Linux, Bash, GNU make, a C++ compiler, GNU x86 binutils, Python 3.10+
and Verilator (tested with 5.032). From the repository root run

```sh
sh system/generic_pentium/scripts/run_system.sh --rtl
```

The first start compiles the CPU models. Open the URL printed by the
server. Choose the CPU and ISA cards with power off. The diagnostic reads
the reset signature, tests RAM and arithmetic, checks the 8255 parallel
loopback and probes AdLib status. The [board](../_socket_pc/rtl/socket_pc.sv)
connects the CPU to the repository's Intel 8255 and Yamaha YM3812-based
AdLib designs. The host supplies memory and displays the text at B8000h.
The simulation advances in batches on display, keyboard and capture requests.

## Web interface and waveform

![Intel Pentium P5 running the RTL diagnostic](assets/rtl.jpg)

Select **Repository RTL**, **Intel Pentium P5**, **AdLib** and **8255 loopback**.
Power on and type `hello`. Reset DX should read `0x0517`. **Save 256 clocks**
downloads the next 256 board cycles as VCD. Open the file in a waveform
viewer and find a valid I/O read at port 64h. The screenshot shows the
text console. The trace is viewed separately.

The monitor accepts letters, digits, space and Enter. It runs from ROM
without a BIOS, disk, VGA controller or external interrupts. Sound output
is muted. Switch engines while off for floppy boot and other card models.

## QEMU alternative

![Generic Pentium running the CPUID and keyboard diagnostic](assets/web-interface.jpg)

Select **Intel Pentium MMX**, **VGA PCI**, **Sound Blaster 16** and **AMD PCnet** for
the network slot. Power on, wait for the keyboard test, click the display
and type `hello`. The screen shows guest output. QEMU mode has no waveform.

### Launch QEMU

On Linux install Python 3.10+, GNU binutils for x86, QEMU system x86 with
its standard device modules and SeaBIOS. The tested QEMU version is 10.0.13.
From the repository root run

```sh
sh system/generic_pentium/scripts/run_system.sh
```

Open [the front panel](http://127.0.0.1:8586/). Set `PORT` to override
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
