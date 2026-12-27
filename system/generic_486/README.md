# Generic 486 · Socket 3

The [Intel 486 family](https://en.wikipedia.org/wiki/I486) debuted in **1989**.
The on-chip cache and pipelined core reduced the need to fetch every instruction over the external bus. DX chips integrated floating-point hardware.
This lab uses a later [Socket 3](https://en.wikipedia.org/wiki/Socket_3)
profile, 16 MiB RAM and ISA cards. It runs QEMU system emulation with
SeaBIOS. Open **Tutorial** to compare instruction features between boots.

## Web interface and waveform

![Generic 486 running the CPUID and keyboard diagnostic](assets/web-interface.jpg)

Select **Intel 486DX2**, **Cirrus Logic GD54xx**, **Sound Blaster 16** and **Empty** for
the network slot. Power on, wait for the keyboard test, click the display
and type `hello`. The screen shows guest output. There is no RTL waveform.

## Run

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
