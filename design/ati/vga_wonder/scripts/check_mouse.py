#!/usr/bin/env python3
"""Bus mouse registers on the RTL card, against vgadoc's 18820 description.

usage: check_mouse.py ROM.bin LIBVGAW.so
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cosim  # noqa: E402

GRAY = (0, 1, 3, 2)          # {B,A}: A leads B for increasing counts


def main():
    rom = open(sys.argv[1], "rb").read()
    why, c = cosim.boot(rom, sys.argv[2], ["4=1600"])
    lib, h = c.lib, c.h
    fails, n = [], 0

    def check(ok, what):
        nonlocal n
        n += 1
        print(("PASS " if ok else "FAIL ") + what)
        if not ok:
            fails.append(what)

    def rd(p):
        return lib.vgaw_io_read(h, p)

    def wr(p, v):
        lib.vgaw_io_write(h, p, v)

    def move(dx, dy, buttons=7, en=1, sec=0):
        x = y = 0
        for i in range(max(abs(dx), abs(dy))):
            x += (dx > 0) - (dx < 0) if i < abs(dx) else 0
            y += (dy > 0) - (dy < 0) if i < abs(dy) else 0
            lib.vgaw_mouse(h, GRAY[x % 4], GRAY[y % 4], buttons, en, sec)
            lib.vgaw_run(h, 4)
        lib.vgaw_mouse(h, GRAY[x % 4], GRAY[y % 4], buttons, en, sec)
        lib.vgaw_run(h, 8)

    def counts(base=0x23C):
        wr(base + 2, 0x80)                       # hold
        got = []
        for sel in range(4):
            wr(base + 2, 0x80 | sel << 5)
            got.append(rd(base) & 0x0F)
        wr(base + 2, 0x10)
        sx = lambda v: v - 256 if v > 127 else v
        return sx(got[0] | got[1] << 4), sx(got[2] | got[3] << 4)

    lib.vgaw_mouse(h, 0, 0, 7, 1, 0)
    lib.vgaw_run(h, 8)
    counts()
    move(37, -5)
    got = counts()
    check(got == (37, -5), f"X/Y counters after 37 right, 5 up: {got}")
    wr(0x23D, 0xA5)
    check(rd(0x23D) == 0xA5, "port B holds the detection value written to it")
    lib.vgaw_mouse(h, 0, 0, 0b010, 1, 0)          # left and right pressed
    lib.vgaw_run(h, 8)
    b = rd(0x23C) & 0xE0
    check(b == 0x40, f"buttons: left (bit 7) and right (bit 5) read 0, middle 1 (got {b:02X})")
    check(rd(0x23E) & 0x0F == 8, "port C low nibble reads the IRQ strap")
    wr(0x23E, 0x10)
    check(lib.vgaw_mouse_irqs(h, 10000) == 0, "no interrupts while port C bit 4 is set")
    wr(0x23E, 0x00)
    irqs = lib.vgaw_mouse_irqs(h, 10000)
    check(4 <= irqs <= 6, f"interrupts at the timer rate when enabled ({irqs} in 10000 clocks, tick 2000)")
    wr(0x23E, 0x10)
    wr(0x23F, 0x08)                              # bit set/reset: clear port C bit 4
    check(lib.vgaw_mouse_irqs(h, 4100) > 0, "control word bit reset enables interrupts")
    lib.vgaw_mouse(h, 0, 0, 7, 1, 1)             # secondary address
    lib.vgaw_run(h, 8)
    wr(0x239, 0x3C)
    check(rd(0x239) == 0x3C and rd(0x23D) == -1, "secondary setting answers 238h and not 23Ch")
    lib.vgaw_mouse(h, 0, 0, 7, 0, 0)
    lib.vgaw_run(h, 8)
    check(rd(0x23D) == -1, "disabled mouse does not drive the bus")
    print(f"{'FAIL' if fails else 'PASS'}: {n - len(fails)}/{n} mouse checks")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
