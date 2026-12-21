# Pac-Man watchdog never released the Z80 from reset

The first local run using the original Midway ROM reached 450,001
watchdog resets after 450,002 simulation steps. The PC and retired
instruction count stayed at zero. The draft had no completed
original-ROM verification run, so the failure surfaced during the cabinet
bring-up.

The watchdog threshold was written as `4'd16`. Four bits truncate 16 to zero,
and the zero-valued counter matched the expiry threshold as soon as reset
released. The counter and threshold now use five bits. The bring-up also
found that board peripherals were selected by the Z80's I/O-cycle flag
instead of memory address, so watchdog service writes could not reach the
timer. The board now decodes memory-mapped I/O and latches the interrupt
vector from Z80 port 00h as specified in the
[MAME Pac-Man board and port maps](https://github.com/mamedev/mame/blob/master/src/mame/pacman/pacman.cpp).

The backend smoke test runs the real ROM beyond the 16-frame expiry window
and requires instruction retirement, updated video RAM, and zero watchdog
resets. A separate live browser run also observed recurring interrupts
and a changing Z80 bus trace. [Verification report](../system/pac_man/report/final_report.md)
