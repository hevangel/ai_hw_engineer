#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Checks on the 28800 RTL card running the ATI BIOS.

usage: check_card.py WORK_DIR [frames|other]   (after get_inputs.py, build_cosim.sh)

frames: the BIOS sets each mode, a program writes a known screen and the
captured frame is compared with an image rebuilt from what the program wrote.
other: banking and memory size, clock rates and the InPort mouse.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.append(os.path.join(HERE, "..", "..", "vga_wonder", "scripts"))
import cosim_plus as cp  # noqa: E402
import check_frames as cf  # noqa: E402  (18800 helpers: patterns, palette paths)

CHARGER = "bios.lo32"
XLPLUS = "VGAWonder1024D_XL_Plus_VGABIOS_U19.lo32"
fails, total = [], 0


def check(ok, what):
    global total
    total += 1
    print(("PASS " if ok else "FAIL ") + what, flush=True)
    if not ok:
        fails.append(what)


def compare(img, exp, name):
    shape = (len(img), sorted({len(l) for l in img}))
    if shape != (len(exp), [len(exp[0])]):
        check(False, f"{name}: displayed {shape[1]} x {shape[0]}, expected {len(exp[0])} x {len(exp)}")
        return
    bad = sum(a != b for x, y in zip(img, exp) for a, b in zip(x, y))
    check(bad == 0, f"{name}: {len(exp[0])} x {len(exp)} pixels"
                    + (f", {bad} differ" if bad else " equal the rebuilt image"))


def run(work, name, mode, code, expect, rom=CHARGER, mem=1024, word=("4=1600", "8=5000")):
    why, card = cp.boot(work, rom, mem, word)
    why = why if why != "ok" else cp.mode_set(card, mode)
    why = why if why != "ok" else cf.program(card, code)
    check(why == "ok", f"{name}: BIOS sets mode {mode:02X}h and the program runs ({why})")
    if why == "ok":
        compare(card.frame(), expect(card), name)


def text(work, name, mode, cols, rows, height):
    why, card = cp.boot(work, CHARGER)
    why = why if why != "ok" else cp.mode_set(card, mode)
    why = why if why != "ok" else cf.program(card, cf.text_code(cols, rows))
    check(why == "ok", f"{name}: BIOS sets mode {mode:02X}h and the program runs ({why})")
    glyph = [[card.font.get(ch * 32 + sl, 0) for sl in range(height)] for ch in range(256)]
    check(sum(any(g) for g in glyph) >= 230, f"{name}: the BIOS loaded a font")
    dots = 8 if card.reg.get((0x3C4, 1), 0) & 1 else 9
    lge = card.reg.get((0x3C0, 0x10), 0) & 4
    exp = []
    for r in range(rows):
        for sl in range(height):
            line = []
            for c in range(cols):
                ch, at = cf.cell(r, c, cols)
                bits = glyph[ch][sl]
                for j in range(dots):
                    g = bits >> (7 - j) & 1 if j < 8 else (bits & 1 if lge and 0xC0 <= ch <= 0xDF else 0)
                    line.append(cf.rgb(card, at & 15 if g else at >> 4))
            exp.append(line)
    compare(card.frame(), exp, name)


def banked_plane_code(count):
    """`count` bytes into each map, 64 KB per bank (B2h bits 4-1)."""
    code = bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0, 0xFC])
    for bank in range((count + 0xFFFF) >> 16):
        code += cf.out8(0x1CE, 0xB2) + cf.out8(0x1CF, bank << 1)
        n = min(count - bank * 0x10000, 0x10000)
        for p in range(4):
            code += bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 1 << p, 0xEF, 0x31, 0xFF,
                           0xB9, n & 0xFF, n >> 8 & 0xFF]) + cf.pattern_loop(37 * p + 11 * bank)
    return code + bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 0x0F, 0xEF])


def planar_image(card, width, lines, stride):
    def px(x, y):
        off = y * stride + x // 8
        low, bank = off & 0xFFFF, off >> 16
        return sum((cf.pat(low, 37 * p + 11 * bank) >> (7 - x % 8) & 1) << p for p in range(4))
    return [[cf.rgb(card, px(x, y)) for x in range(width)] for y in range(lines)]


def packed_image(card, w, h):
    return [[cf.rgb8(card, cf.pat((y * w + x) & 0xFFFF, ((y * w + x) >> 16) * 7))
             for x in range(w)] for y in range(h)]


def frames(work):
    text(work, "mode 03h 720x400 text", 0x03, 80, 25, 16)
    text(work, "mode 23h 132x25 text", 0x23, 132, 25, 16)
    text(work, "mode 33h 132x44 text", 0x33, 132, 44, 8)
    for mode, w, h, shown in ((0x61, 640, 400, 400), (0x62, 640, 480, 480), (0x63, 800, 600, 600)):
        def expect(c, w=w, h=shown):
            return packed_image(c, w, h)
        run(work, f"mode {mode:02X}h {w}x{h}x256", mode, cf.packed_code((w * h + 0xFFFF) >> 16), expect)
    run(work, "mode 65h 1024x768x16 packed interlaced", 0x65, cf.packed_code(6),
        lambda c: [[cf.rgb(c, cf.pat((y * 512 + x // 2) & 0xFFFF, ((y * 512 + x // 2) >> 16) * 7)
                              >> (0 if x & 1 else 4) & 15) for x in range(1024)] for y in range(768)])

    def four(c):
        img = []
        for y in range(768):
            line = []
            for x in range(1024):
                off, j = y * 64 + x // 16, x % 16
                pl = [cf.pat(off, 37 * p) >> (7 - j // 2) & 1 for p in range(4)]
                line.append(cf.rgb(c, (pl[1] << 1 | pl[0]) if j & 1 else (pl[3] << 1 | pl[2])))
            img.append(line)
        return img
    run(work, "mode 67h 1024x768x4 interlaced", 0x67, cf.plane_code(64 * 768), four)
    for mode in (0x54, 0x6A):
        run(work, f"mode {mode:02X}h 800x600x16", mode, banked_plane_code(100 * 600),
            lambda c: planar_image(c, 800, 600, 100))
    run(work, "mode 55h 1024x768x16 planar, two banks", 0x55, banked_plane_code(128 * 768),
        lambda c: planar_image(c, 1024, 768, 128))
    run(work, "mode 64h 1024x768x256 (XL Plus BIOS), 12 banks", 0x64, cf.packed_code(12),
        lambda c: packed_image(c, 1024, 768), rom=XLPLUS)
    # CGA and Hercules: no EEPROM word was found that makes this BIOS turn
    # emulation on, so the program sets B4h itself, as a utility would
    def emulate(name, vga_mode, b4, seg, size, regs6845, before, after, expect):
        pre = [(0x1CE, 0xB4), (0x1CF, b4)] + before + regs6845 + after
        why, card = cp.boot(work, CHARGER)
        why = why if why != "ok" else card.call(bytes([0xB8, vga_mode, 0x00, 0xCD, 0x10]))
        why = why if why != "ok" else cf.program(card, cf.emu_code(seg, size, pre))
        check(why == "ok", f"{name}: program runs ({why})")
        compare(card.frame(), expect(card), name)

    def crtc(base, values):
        return [(base + (i & 1), v) for r, x in enumerate(values) for i, v in enumerate((r, x))]
    cga6845 = crtc(0x3D4, [0x38, 0x28, 0x2D, 0x0A, 0x7F, 0x06, 0x64, 0x70, 0x02, 0x01])
    # 8-dot characters (Sequencer 01h), as on a card powered up as a CGA
    emulate("CGA 640x200", 0x03, 1, 0xB800, 0x4000, cga6845,
            [(0x3C4, 0x01), (0x3C5, 0x01), (0x3D8, 0x02), (0x3D9, 0x0F)],
            [(0x3D8, 0x1A)],
            lambda c: [[cf.rgb(c, 15 if cf.pat((line // 2 & 1) * 0x2000 + (line // 4) * 80 + x // 8, 0x5A)
                               >> (7 - x % 8) & 1 else 0) for x in range(640)] for line in range(400)])
    herc6845 = crtc(0x3B4, [0x35, 0x2D, 0x2E, 0x07, 0x5B, 0x02, 0x57, 0x57, 0x02, 0x03])

    def herc(c):
        return [[cf.rgb(c, 7 if y < 348 and cf.pat((y % 4) * 0x2000 + (y // 4) * 90 + x // 8, 0x5A)
                        >> (7 - x % 8) & 1 else 0) for x in range(720)] for y in range(400)]
    for page, seg, m3b8 in ((0, 0xB000, 0x0A), (1, 0xB800, 0x8A)):
        emulate(f"Hercules 720x348 page {page}", 0x03, 2, seg, 0x8000, herc6845,
                [(0x3BF, 0x03), (0x3B8, 0x02)], [(0x3B8, m3b8)], herc)


def other(work):
    why, c = cp.boot(work, CHARGER)
    lib, h = c.lib, c.h

    def ati(i, v):
        lib.vgaw_io_write(h, 0x1CE, i)
        lib.vgaw_io_write(h, 0x1CF, v)

    def rd_ati(i):
        lib.vgaw_io_write(h, 0x1CE, i)
        return lib.vgaw_io_read(h, 0x1CF)

    why = why if why != "ok" else cp.mode_set(c, 0x62)
    check(why == "ok", f"banking: mode 62h set ({why})")
    check(rd_ati(0xAA) == 5 and rd_ati(0xB0) & 0x18 == 0x08, "chip revision 5 and 1 MB read back")
    for bank in range(16):
        ati(0xB2, bank << 1)
        lib.vgaw_mem_write(h, 0xA0123, 0x40 + bank)
    got = []
    for bank in range(16):
        ati(0xB2, bank << 1)
        got.append(lib.vgaw_mem_read(h, 0xA0123))
    check(got == [0x40 + b for b in range(16)], "16 banks of 64 KB hold distinct bytes")
    ati(0xBE, c.ati.get(0xBE, 0) | 0x08)
    ati(0xB2, 3 << 1 | 1 << 5 | 1)               # write bank 3, read bank 9
    check(lib.vgaw_mem_read(h, 0xA0123) == 0x49, "dual banks: read bank 9 while write bank is 3")
    lib.vgaw_mem_write(h, 0xA0123, 0x99)
    ati(0xBE, c.ati.get(0xBE, 0) & ~0x08)
    ati(0xB2, 3 << 1)
    check(lib.vgaw_mem_read(h, 0xA0123) == 0x99, "dual banks: the write landed in bank 3")
    for kb, banks in ((256, 4), (512, 8)):
        why, c = cp.boot(work, CHARGER, kb)
        lib, h = c.lib, c.h
        why = why if why != "ok" else cp.mode_set(c, 0x62)
        ati(0xB2, 0)
        lib.vgaw_mem_write(h, 0xA0200, 0x11)
        ati(0xB2, banks << 1)
        lib.vgaw_mem_write(h, 0xA0200, 0x22)
        ati(0xB2, 0)
        check(why == "ok" and lib.vgaw_mem_read(h, 0xA0200) == 0x22,
              f"{kb} KB card: bank {banks} wraps to bank 0")

    # rates: ATI 18811-0 frequencies (86Box table), CRTC values from the BIOS
    mhz = [30.240, 32.000, 110.000, 80.000, 42.954, 48.771, 92.400, 36.000,
           39.910, 44.900, 75.000, 65.000, 50.350, 56.640, 14.318, 44.900]
    want = {0x03: (31.47, 70.1), 0x12: (31.47, 59.9), 0x62: (31.47, 59.9), 0x63: (35.16, 56.2),
            0x65: (35.52, 86.96), 0x67: (35.52, 86.96)}
    for mode, (khz, hz) in want.items():
        why, c = cp.boot(work, CHARGER)
        why = why if why != "ok" else cp.mode_set(c, mode)
        clock = c.lib.vgaw_clock(c.h)
        r = lambda i: c.reg.get((0x3D4, i), 0)
        cell = 16 if c.ati.get(0xB6, 0) & 0x18 else 8 if c.reg.get((0x3C4, 1), 0) & 1 else 9
        vtotal = (r(6) | (r(7) & 1) << 8 | (r(7) >> 5 & 1) << 9) + 2
        vtotal *= 2 if r(0x17) & 4 else 1
        fh = mhz[clock >> 2] / ((clock & 3) + 1) / ((r(0) + 5) * cell) * 1000
        fv = fh * 1000 / (vtotal / 2 if c.interlaced() else vtotal)
        check(why == "ok" and abs(fh - khz) / khz < 0.02 and abs(fv - hz) / hz < 0.02,
              f"mode {mode:02X}h: {fh:.2f} kHz {fv:.2f} Hz (want {khz} / {hz})")

    why, c = cp.boot(work, CHARGER)
    lib, h = c.lib, c.h
    gray = (0, 1, 3, 2)

    def out(p, v):
        lib.vgaw_io_write(h, p, v)

    def inp(p):
        return lib.vgaw_io_read(h, p)

    def reg(i):
        out(0x23C, i)
        return inp(0x23D)
    lib.vgaw_mouse(h, 0, 0, 7, 1, 0)
    lib.vgaw_run(h, 8)
    out(0x23C, 0x80)
    sig = [inp(0x23E) for _ in range(4)]
    check(sig in ([0xDE, 0x12, 0xDE, 0x12], [0x12, 0xDE, 0x12, 0xDE]), f"InPort signature alternates {sig}")
    for i in range(1, 38):
        lib.vgaw_mouse(h, gray[i % 4], gray[(-min(i, 5)) % 4], 0b011, 1, 0)   # left down
        lib.vgaw_run(h, 4)
    lib.vgaw_run(h, 8)
    out(0x23C, 7)
    out(0x23D, 0x20)                               # hold
    got = (reg(0), reg(1), reg(2))
    check(got == (0xE4, 37, 0xFB), "held state: moved, left pressed, X 37, Y -5 (got %02X %d %02X)" % got)
    check(lib.vgaw_mouse_irqs(h, 10000) == 0, "no interrupts before enable")
    out(0x23C, 7)
    out(0x23D, 0x11)                               # timer interrupt, 30 Hz
    n = lib.vgaw_mouse_irqs(h, 10000)
    check(4 <= n <= 6, f"timer interrupts at the selected rate ({n} in 10000 clocks, tick 2000)")


def main():
    work = os.path.abspath(sys.argv[1])
    part = sys.argv[2] if len(sys.argv) > 2 else None
    if part != "other":
        frames(work)
    if part != "frames":
        other(work)
    print(f"{'FAIL' if fails else 'PASS'}: {total - len(fails)}/{total} checks")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
