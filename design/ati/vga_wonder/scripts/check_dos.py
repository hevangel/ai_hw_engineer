#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""ATI's own DOS utilities, unmodified, on the RTL card.

usage: check_dos.py WORK_DIR   (after get_inputs.py, get_tools.py, build_cosim.sh)

VINSTALL.EXE (1993) switches to the four 132-column modes, L43.COM (1987)
loads the 8x8 font, CLR.COM (1988) clears the screen and VVESA.COM (1993)
installs the VESA BIOS extension. VVESA modes are filled through its own
window function (AX=4F05h), so the bank switching is ATI's code. DOS is the
stub in dos.py.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.append(HERE)
import cosim  # noqa: E402
import dos  # noqa: E402
import check_frames as cf  # noqa: E402
from unicorn.x86_const import UC_X86_REG_AX  # noqa: E402

fails, total = [], 0


def check(ok, what):
    global total
    total += 1
    print(("PASS " if ok else "FAIL ") + what, flush=True)
    if not ok:
        fails.append(what)


def compare(img, exp, name, ignore=0):
    """`ignore`: dots at the left of the first `ignore` rows (the cursor)."""
    shape = (len(img), sorted({len(l) for l in img}))
    if shape != (len(exp), [len(exp[0])]):
        check(False, f"{name}: displayed {shape[1]} x {shape[0]}, expected {len(exp[0])} x {len(exp)}")
        return
    bad = sum(a != b and not (y < ignore and x < 9)
              for y, (p, q) in enumerate(zip(img, exp)) for x, (a, b) in enumerate(zip(p, q)))
    check(bad == 0, f"{name}: {len(exp[0])} x {len(exp)} pixels"
                    + (f", {bad} differ" if bad else " equal the rebuilt image"))


def text_screen(card, name, cols, rows):
    """Write a known text screen and compare the frame with the loaded font."""
    colour = card.port.get(0x3C2, 0) & 1
    crtc = lambda i: card.reg.get((0x3D4 if colour else 0x3B4, i), 0)
    height = (crtc(9) & 0x1F) + 1
    code = cf.text_code(cols, rows)
    if not colour:                                  # text memory at B000h
        code = code.replace(b"\xb8\x00\xb8\x8e\xc0", b"\xb8\x00\xb0\x8e\xc0")
    why = cf.program(card, code)
    glyph = [[card.font.get(ch * 32 + sl, 0) for sl in range(height)] for ch in range(256)]
    loaded = sum(any(g) for g in glyph)
    check(why == "ok" and loaded >= 230, f"{name}: {loaded}/256 glyphs of 8x{height} loaded ({why})")
    dots = 8 if card.reg.get((0x3C4, 1), 0) & 1 else 9
    lge = card.reg.get((0x3C0, 0x10), 0) & 4
    mono = card.reg.get((0x3C0, 0x10), 0) & 2      # underline: ibm_vga's rule (EGA E22)
    exp = []
    for r in range(rows):
        for sl in range(height):
            line = []
            for c in range(cols):
                ch, at = cf.cell(r, c, cols)
                bits = glyph[ch][sl]
                for j in range(dots):
                    g = bits >> (7 - j) & 1 if j < 8 else (bits & 1 if lge and 0xC0 <= ch <= 0xDF else 0)
                    if mono and (at & 0x77) == 0x01 and sl == crtc(0x14) & 0x1F:
                        g = 1                       # monochrome underline
                    line.append(cf.rgb(card, at & 15 if g else at >> 4))
            exp.append(line)
    # scan lines the CRTC shows below the last character row are blank
    # (132x25 with 8x14 runs 352 lines)
    vde = crtc(0x12) | (crtc(7) >> 1 & 1) << 8 | (crtc(7) >> 6 & 1) << 9
    exp += [[cf.rgb(card, 0)] * len(exp[0]) for _ in range(vde + 1 - len(exp))]
    compare(card.frame(), exp, name)


def int10(card, ax, bx=0, cx=0, dx=0):
    """One INT 10h call from the application segment; returns AX."""
    w = lambda op, v: bytes([op, v & 0xFF, v >> 8 & 0xFF])
    why = card.call(w(0xB8, ax) + w(0xBB, bx) + w(0xB9, cx) + w(0xBA, dx) + b"\xcd\x10",
                    seg=dos.APP, off=0)
    return card.mu.reg_read(UC_X86_REG_AX) if why == "ok" else -1


def run(boot, tools, vesa_modes):
    """`boot()` returns a card with the DOS mix-in after the BIOS init;
    `vesa_modes`: (mode, width, height) the card must offer."""
    tool = lambda n: open(os.path.join(tools, n), "rb").read()

    def fresh():
        card = boot()
        int10(card, 0x0003)
        return card

    def ran(card, name, tail=""):
        ok = card.run_program(tool(name), tail)
        check(ok, f"{name} {tail}".strip() + " runs and exits"
              + (f" (unknown INT 21h {card.unknown})" if card.unknown else ""))
        return ok

    for tail, cols, rows in (("C132x25", 132, 25), ("C132x44", 132, 44),
                             ("M132x25", 132, 25), ("M132x44", 132, 44)):
        card = fresh()
        if tail[0] == "M":                             # equipment word: mono
            card.mu.mem_write(0x410, b"\x30\x00")
            int10(card, 0x0007)
        ran(card, "VINSTALL.EXE", tail)
        got = (card.mu.mem_read(0x44A, 1)[0], card.mu.mem_read(0x484, 1)[0] + 1)
        check(got == (cols, rows), f"VINSTALL {tail}: BIOS reports {got[0]}x{got[1]}")
        if got == (cols, rows):
            text_screen(card, f"{cols}x{rows} screen after VINSTALL {tail}", cols, rows)

    card = fresh()
    ran(card, "L43.COM")
    rows = card.mu.mem_read(0x484, 1)[0] + 1
    check(rows == 50, f"L43.COM: BIOS reports {rows} rows")
    text_screen(card, "80x50 screen after L43.COM", 80, 50)

    ran(card, "CLR.COM")
    check(card.mu.mem_read(0x450, 2) == bytearray(2), "CLR.COM: cursor at 0,0")
    compare(card.frame(), [[cf.rgb(card, 0)] * 720 for _ in range(400)],
            "80x50 screen after CLR.COM", ignore=8)

    card = fresh()
    ran(card, "VVESA.COM")
    print("     " + " ".join(card.text.split())[:110])
    info = 0x70000

    def vesa_info(ax, cx=0):
        w = lambda op, v: bytes([op, v & 0xFF, v >> 8])
        code = w(0xB8, info >> 4) + b"\x8e\xc0\x31\xff" + w(0xB8, ax) + w(0xB9, cx) + b"\xcd\x10"
        why = card.call(code, seg=dos.APP, off=0)
        return card.mu.reg_read(UC_X86_REG_AX) if why == "ok" else -1

    ax = vesa_info(0x4F00)
    check(ax == 0x004F and card.mu.mem_read(info, 4) == b"VESA", f"VESA function 00h (AX={ax:04X})")

    for mode, w, h in vesa_modes:
        name = f"VESA mode {mode:03X}h {w}x{h}x256"
        ax = vesa_info(0x4F01, mode)
        m = card.mu.mem_read(info, 32)
        word = lambda i: m[i] | m[i + 1] << 8
        gran, pitch = word(4), word(16)
        if ax != 0x004F or not (word(0) & 1) or pitch != w or (word(18), word(20)) != (w, h) or not gran:
            check(False, f"{name}: mode info AX={ax:04X} attr {word(0):04X} pitch {pitch}")
            continue
        ax = int10(card, 0x4F02, mode)
        check(ax == 0x004F, f"{name}: set, {pitch} bytes/line, {gran} KB granularity (AX={ax:04X})")
        size = pitch * h
        bad = []
        for bank in range((size + 0xFFFF) >> 16):
            ax = int10(card, 0x4F05, 0, 0, bank * 64 // gran)
            count = min(size - bank * 0x10000, 0x10000)
            why = cf.program(card, bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0, 0xFC, 0x31, 0xFF,
                                          0xB9, count & 0xFF, count >> 8 & 0xFF])
                             + cf.pattern_loop(bank * 11))
            if ax != 0x004F or why != "ok":
                bad.append((bank, ax, why))
        check(not bad, f"{name}: banks selected through function 05h" + (f" {bad[:2]}" if bad else ""))
        exp = [[cf.rgb8(card, cf.pat((y * w + x) & 0xFFFF, ((y * w + x) >> 16) * 11))
                for x in range(w)] for y in range(h)]
        img = card.frame()
        # the 18800's 800x600 timing shows 602 lines (CRTC 17h bit 2)
        compare(img[:h] if h == 600 and len(img) == 602 else img, exp, name)


def finish():
    print(f"{'FAIL' if fails else 'PASS'}: {total - len(fails)}/{total} DOS utility checks")
    sys.exit(1 if fails else 0)


class DosCard(dos.Dos, cosim.RtlCard):
    pass


def main():
    work = sys.argv[1]
    rom = open(os.path.join(work, "inputs", "vgawonder_v3.bin"), "rb").read()

    def boot():
        args = argparse.Namespace(fill=0, word=["4=1600", "8=5000"], monitor="colour", mem=512)
        card = DosCard(rom, args, os.path.join(work, "cosim", "libvgaw.so"))
        card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0]))
        return card

    run(boot, os.path.join(work, "inputs", "tools"),
        ((0x100, 640, 400), (0x101, 640, 480), (0x103, 800, 600)))
    finish()


if __name__ == "__main__":
    main()
