#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Frame checks: BIOS V3-1.02 on the RTL card, pixel compared.

usage: check_frames.py ROM.bin LIBVGAW.so

For each mode the ROM sets it, a small program writes a known screen and one
complete frame is captured. The expected image is built here from what the
CPU wrote, never from RTL state: the character generator bytes written to
plane 2 (the ROM patches some 9-dot glyphs), the attribute palette and the
DAC, following the standard VGA text and planar formats. Written glyphs are
also compared with the ROM's font tables.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cosim  # noqa: E402


def cell(r, c, cols):
    ch = (r * cols + c * 7) & 0xFF
    at = ((r + c) % 15 + 1) | (((r + 2 * c) % 8) << 4)
    if at >> 4 == at & 15:
        at ^= 8
    return ch, at & 0x7F


def rgb(card, index):
    """Attribute palette -> DAC address (Mode Control bit 7 = 0) -> 18 bits."""
    pal = card.reg.get((0x3C0, index), 0) & 0x3F
    csel = card.reg.get((0x3C0, 0x14), 0)
    dac = card.dac[(csel >> 2 & 3) << 6 | pal]
    return dac[0] | dac[1] << 6 | dac[2] << 12


def program(card, code):
    return card.call(code, seg=0x3000, off=0)        # clear of the low-memory stubs


def text_code(cols, rows):
    # MOV AH,2 ; BH=0 ; DX = row `rows` (cursor off screen) ; INT 10h
    code = bytes([0xB4, 0x02, 0xB7, 0x00, 0xBA, 0x00, rows, 0xCD, 0x10])
    code += bytes([0xB8, 0x00, 0xB8, 0x8E, 0xC0])           # ES = B800
    for r in range(rows):
        for c in range(cols):
            ch, at = cell(r, c, cols)
            off = 2 * (r * cols + c)
            code += bytes([0x26, 0xC7, 0x06, off & 0xFF, off >> 8, ch, at])
    return code


def planar_code(stride, lines):
    code = bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0, 0xFC])      # ES = A000, CLD
    n = stride * lines
    for p in range(4):
        code += bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 1 << p, 0xEF])
        code += bytes([0x31, 0xFF, 0xB9, n & 0xFF, n >> 8, 0xB0, [0x55, 0x33, 0x0F, 0x00][p],
                       0xF3, 0xAA])
    # plane 3 set on lines 10..19 only
    code += bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 0x08, 0xEF, 0xBF, (10 * stride) & 0xFF,
                   (10 * stride) >> 8, 0xB9, (10 * stride) & 0xFF, (10 * stride) >> 8,
                   0xB0, 0xFF, 0xF3, 0xAA])
    return code + bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 0x0F, 0xEF])


def pattern_loop(k):
    """64 KB (or CX bytes) of AL = DIl + DIh + k at ES:DI."""
    return bytes([0x89, 0xF8, 0x00, 0xE0, 0x04, k & 0xFF, 0xAA, 0xE2, 0xF7])


def pat(off, k):
    return (off + (off >> 8) + k) & 0xFF


def packed_code(pages):
    """Manual App. B page select (1CEh index B2h, mask E1h), 64 KB per page."""
    code = bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0, 0xFC])
    for pg in range(pages):
        code += bytes([0xBA, 0xCE, 0x01, 0xB0, 0xB2, 0xEE, 0x42, 0xEC, 0x24, 0xE1,
                       0x0C, pg << 1, 0xEE, 0x31, 0xFF, 0x31, 0xC9]) + pattern_loop(pg * 7)
    return code


def plane_code(count):
    """`count` bytes into each map through the Map Mask, map p offset by 37p."""
    code = bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0, 0xFC])
    for p in range(4):
        code += bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 1 << p, 0xEF, 0x31, 0xFF,
                       0xB9, count & 0xFF, count >> 8]) + pattern_loop(37 * p)
    return code + bytes([0xBA, 0xC4, 0x03, 0xB8, 0x02, 0x0F, 0xEF])


def out8(port, v):
    return bytes([0xBA, port & 0xFF, port >> 8, 0xB0, v, 0xEE])


def emu_code(seg, size, pre):
    """pre: (port, value) writes; then `size` pattern bytes at seg:0."""
    code = b"".join(out8(p, v) for p, v in pre)
    code += bytes([0xB8, seg & 0xFF, seg >> 8, 0x8E, 0xC0, 0xFC, 0x31, 0xFF,
                   0xB9, size & 0xFF, size >> 8]) + pattern_loop(0x5A)
    return code


def rgb8(card, v):
    """256-colour path: attribute palette per nibble, then the DAC."""
    pal = lambda n: card.reg.get((0x3C0, n), 0) & 15
    d = card.dac[pal(v >> 4) << 4 | pal(v & 15)]
    return d[0] | d[1] << 6 | d[2] << 12


def main():
    rom = open(sys.argv[1], "rb").read()
    lib = sys.argv[2]
    fails, n = [], 0

    def check(ok, what):
        nonlocal n
        n += 1
        print(("PASS " if ok else "FAIL ") + what, flush=True)
        if not ok:
            fails.append(what)

    def find_font(height):
        for base in range(0, len(rom) - 256 * height):
            if (rom[base + 0x20 * height:base + 0x21 * height] == bytes(height)
                    and rom[base + 0xDB * height:base + 0xDC * height] == b"\xff" * height
                    and rom[base:base + height] == bytes(height)
                    and any(rom[base + 0x41 * height:base + 0x42 * height])):
                return base
        return None

    fonts = {h: find_font(h) for h in (8, 14, 16)}
    check(all(v is not None for v in fonts.values()),
          "ROM fonts located: " + " ".join(f"8x{h} at {v:04X}h" for h, v in fonts.items() if v))

    def compare(img, exp, name):
        shape = (len(img), sorted({len(l) for l in img}))
        if shape != (len(exp), [len(exp[0])]):
            check(False, f"{name}: displayed {shape[1]} x {shape[0]}, expected {len(exp[0])} x {len(exp)}")
            return
        bad = sum(a != b for x, y in zip(img, exp) for a, b in zip(x, y))
        check(bad == 0, f"{name}: {len(exp[0])} x {len(exp)} pixels"
                        + (f", {bad} differ" if bad else " equal the rebuilt image"))

    def text(name, mode, cols, rows, height, words):
        why, card = cosim.boot(rom, lib, words)
        why = why if why != "ok" else card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
        why = why if why != "ok" else program(card, text_code(cols, rows))
        check(why == "ok" and card.mu.mem_read(0x449, 1)[0] in (mode, 3),
              f"{name}: ROM boots and sets mode {mode:02X}h on the RTL ({why})")
        glyph = [[card.font.get(ch * 32 + sl, 0) for sl in range(height)] for ch in range(256)]
        same = sum(bytes(g) == rom[fonts[height] + ch * height:fonts[height] + (ch + 1) * height]
                   for ch, g in enumerate(glyph))
        check(same >= 230, f"{name}: {same}/256 loaded glyphs equal the ROM 8x{height} font")
        dots = 8 if card.reg.get((0x3C4, 1), 0) & 1 else 9
        line_graphics = card.reg.get((0x3C0, 0x10), 0) & 4
        exp = []
        for r in range(rows):
            for sl in range(height):
                line = []
                for c in range(cols):
                    ch, at = cell(r, c, cols)
                    bits = glyph[ch][sl]
                    for j in range(dots):
                        g = bits >> (7 - j) & 1 if j < 8 else (bits & 1 if line_graphics and 0xC0 <= ch <= 0xDF else 0)
                        line.append(rgb(card, at & 15 if g else at >> 4))
                exp.append(line)
        compare(card.frame(), exp, name)

    def planar(name, mode, width, height, words):
        why, card = cosim.boot(rom, lib, words)
        why = why if why != "ok" else card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
        why = why if why != "ok" else program(card, planar_code(width // 8, height))
        check(why == "ok" and card.mu.mem_read(0x449, 1)[0] == mode,
              f"{name}: ROM boots and sets mode {mode:02X}h on the RTL ({why})")
        exp = []
        for y in range(height):
            plane = [0x55, 0x33, 0x0F, 0xFF if 10 <= y < 20 else 0x00]
            exp.append([rgb(card, sum((plane[p] >> (7 - x % 8) & 1) << p for p in range(4)))
                        for x in range(width)])
        compare(card.frame(), exp, name)

    vga = ["4=1600"]
    multi = ["4=1600", "8=5000"]
    text("mode 03h 720x400 text", 0x03, 80, 25, 16, vga)
    planar("mode 12h 640x480", 0x12, 640, 480, vga)
    text("mode 33h 132x44 text", 0x33, 132, 44, 8, multi)
    def graphics(name, mode, words, code, expect, mem=512):
        why, card = cosim.boot(rom, lib, words, mem)
        why = why if why != "ok" else card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
        why = why if why != "ok" else program(card, code)
        check(why == "ok" and card.mu.mem_read(0x449, 1)[0] == mode,
              f"{name}: ROM sets mode {mode:02X}h and the program runs ({why})")
        compare(card.frame(), expect(card), name)

    # ATI packed 256-colour modes: one byte per pixel, W bytes per line
    for mode, w, h, pages in ((0x61, 640, 400, 4), (0x62, 640, 480, 5), (0x63, 800, 602, 8)):
        graphics(f"mode {mode:02X}h {w}x{h}x256", mode, multi, packed_code(pages),
                 lambda c, w=w, h=h: [[rgb8(c, pat((y * w + x) & 0xFFFF, ((y * w + x) >> 16) * 7))
                                       for x in range(w)] for y in range(h)])
    # 65h: two 4-bit pixels per byte, 512 bytes per line, interlaced
    graphics("mode 65h 1024x768x16 interlaced", 0x65, multi, packed_code(6),
             lambda c: [[rgb(c, pat((y * 512 + x // 2) & 0xFFFF, ((y * 512 + x // 2) >> 16) * 7)
                             >> (0 if x & 1 else 4) & 15) for x in range(1024)] for y in range(768)])

    # 67h: 2 bits per pixel, 16 pixels per byte position, maps 2/3 first
    def four(c):
        img = []
        for y in range(768):
            line = []
            for x in range(1024):
                off, j = y * 64 + x // 16, x % 16
                pl = [pat(off, 37 * p) >> (7 - j // 2) & 1 for p in range(4)]
                v = (pl[1] << 1 | pl[0]) if j & 1 else (pl[3] << 1 | pl[2])
                line.append(rgb(c, v))
            img.append(line)
        return img
    graphics("mode 67h 1024x768x4 interlaced", 0x67, multi, plane_code(64 * 768), four)

    # 54h: VGA planar, 100 bytes per line
    def planar16(c):
        return [[rgb(c, sum((pat(y * 100 + x // 8, 37 * p) >> (7 - x % 8) & 1) << p
                            for p in range(4))) for x in range(800)] for y in range(602)]
    graphics("mode 54h 800x600x16", 0x54, multi, plane_code(100 * 602), planar16)
    graphics("mode 62h on a 512 KB card, pages 0-4", 0x62, multi, packed_code(5),
             lambda c: [[rgb8(c, pat((y * 640 + x) & 0xFFFF, ((y * 640 + x) >> 16) * 7))
                         for x in range(640)] for y in range(480)])

    def emulation(name, words, mode, code, expect):
        why, card = cosim.boot(rom, lib, words)
        why = why if why != "ok" else card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
        why = why if why != "ok" else program(card, code)
        check(why == "ok", f"{name}: program runs ({why})")
        compare(card.frame(), expect(card), name)

    # CGA: programs write 3D8h/3D9h and the 6845 themselves (the 6845 values
    # below are IBM's for graphics and must not reach the VGA CRTC)
    crtc6845 = [(0x3D4 + (i & 1), v) for r, x in enumerate([0x38, 0x28, 0x2D, 0x0A, 0x7F, 0x06,
                                                            0x64, 0x70, 0x02, 0x01])
                for i, v in enumerate((r, x))]

    def cga(c, hires):
        img = []
        for line in range(400):
            y, row = line // 2, []
            for x in range(640):
                byte = pat((y & 1) * 0x2000 + (y >> 1) * 80 + x // 8, 0x5A)
                if hires:
                    row.append(rgb(c, 15 if byte >> (7 - x % 8) & 1 else 0))
                else:
                    v = byte >> (6 - 2 * (x // 2 % 4)) & 3
                    row.append(rgb(c, 8 | v << 1 | 1 if v else 0))
            img.append(row)
        return img
    emulation("CGA 640x200 (3D8h=1Ah)", ["4=2000"], 3,
              emu_code(0xB800, 0x4000, [(0x3D8, 0x02)] + crtc6845 + [(0x3D9, 0x0F), (0x3D8, 0x1A)]),
              lambda c: cga(c, True))
    emulation("CGA 320x200 (3D8h=0Ah, 3D9h=30h)", ["4=2000"], 3,
              emu_code(0xB800, 0x4000, [(0x3D8, 0x02)] + crtc6845 + [(0x3D9, 0x30), (0x3D8, 0x0A)]),
              lambda c: cga(c, False))

    # Hercules: 720x348, four banks of 90 bytes, page 0 at B000h, page 1 at B800h
    herc6845 = [(0x3B4 + (i & 1), v) for r, x in enumerate([0x35, 0x2D, 0x2E, 0x07, 0x5B, 0x02,
                                                            0x57, 0x57, 0x02, 0x03])
                for i, v in enumerate((r, x))]

    def herc(c):
        return [[rgb(c, 7 if y < 348 and pat((y % 4) * 0x2000 + (y // 4) * 90 + x // 8, 0x5A)
                     >> (7 - x % 8) & 1 else 0) for x in range(720)] for y in range(400)]
    for page, seg, mode3b8 in ((0, 0xB000, 0x0A), (1, 0xB800, 0x8A)):
        emulation(f"Hercules 720x348 page {page}", ["4=3000"], 7,
                  emu_code(seg, 0x8000, [(0x3BF, 0x03), (0x3B8, 0x02)] + herc6845 + [(0x3B8, mode3b8)]),
                  herc)
    print(f"{'FAIL' if fails else 'PASS'}: {n - len(fails)}/{n} frame checks")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
