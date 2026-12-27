# Generic Pentium · Socket 7

The [Intel Pentium family](https://en.wikipedia.org/wiki/Pentium_(original)) debuted in **1993**.
Dual integer pipelines could issue some pairs of instructions together. Later MMX processors added packed integer operations.
This lab uses a later [Socket 7](https://en.wikipedia.org/wiki/Socket_7)
profile, 32 MiB RAM and ISA and PCI cards. It runs QEMU system emulation with
SeaBIOS. Open **Tutorial** to compare instruction features between boots.

## Web interface and waveform

![Generic Pentium running the CPUID and keyboard diagnostic](assets/web-interface.jpg)

Select **Intel Pentium MMX**, **VGA PCI**, **Sound Blaster 16** and **AMD PCnet** for
the network slot. Power on, wait for the keyboard test, click the display
and type `hello`. The screen shows guest output. There is no RTL waveform.

## Run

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
(cd system/_socket_pc && python3 -m unittest)
```

Profiles approximate CPUID identity and selected features using QEMU's x86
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
