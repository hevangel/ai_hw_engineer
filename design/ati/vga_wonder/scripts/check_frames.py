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
    print("OPEN mode 54h 800x600: ATI clock select 3 and CRTC 17h bit 2 are not modelled "
          "(spec 6); not frame-checked")
    print(f"{'FAIL' if fails else 'PASS'}: {n - len(fails)}/{n} frame checks")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
