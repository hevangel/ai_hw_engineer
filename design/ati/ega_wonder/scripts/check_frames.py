#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Frame checks on the full RTL card (rom_run.py --card full).

usage: check_frames.py ROM.bin WORKDIR

BIOS v4.03 boots on the 8086 bench, sets a mode, a small machine-code
program draws a known screen, and the card's displayed area (dots with
display enable, one complete frame) is compared pixel for pixel with an
image rebuilt here. The expected image does not come from the RTL:

* glyphs from the ROM's 8x14 font, found by its 'A' (41h) glyph and the
  space/full-block rows (offset 644Ch in v4.03);
* palette, attribute mode, character width and height from the mode
  parameter table the ROM selected (ATI 18h/19h in the bus log);
* text cells per IBM EGA TR (character at even, attribute at odd address;
  attribute bits 3-0 foreground, 6-4 background with blink enabled);
* planar graphics per IBM EGA TR: Map Mask selects the planes written; a
  dot's palette index is bit 7-k of plane 0-3 bytes.

Tests:
  A  BIOS mode 3 (Enhanced Color Display, monitor switches EGA), text screen
  B  SoftSense: after mode 3 the program reprograms the card as a CGA
     (IBM PC BIOS mode 3 sequence: 3D8h=21h, CRTC 00h-0Fh, 3D8h=29h,
     3D9h=30h) and writes the same screen. Manual 1.0 item 4: CGA text is
     converted to 8x14 on an EGA monitor, so the frame must equal A
  C  the same CGA program with SW8 OFF (enhanced features disabled, the card
     "identical to the IBM EGA", manual App. A): nothing is trapped and the
     frame must differ from A
  D  BIOS mode 10h, a planar pattern written through the Map Mask
  E  screen A, then OUT 3D4h,AX with AX = 010Ch (CRTC 0Ch start address
     high = 01h) as one word OUT. Static prediction from the ROM (spec 5.10,
     routine 4C82): the second FIFO entry has data <= 18h and is replayed as
     an index write, so the start address is unchanged and the frame equals
     A. This also needs the write block: without it the raw write would
     reach the EGA CRTC and the screen would start 256 characters later.
  F  as E with AX = 280Ch (data 28h > 18h): replayed, start address 2800h,
     which shows the BIOS-cleared part of the buffer (07h spaces): every dot
     is palette entry 0
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GLYPH_A = bytes([0x00, 0x00, 0x10, 0x38, 0x6C, 0xC6, 0xC6, 0xFE, 0xC6, 0xC6, 0xC6, 0, 0, 0])
CGA_MODE3 = [0x71, 0x50, 0x5A, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07,
             0x00, 0x00, 0x00, 0x00]            # IBM PC BIOS VIDEO_PARMS, 80x25


def out8(port, val):
    return bytes([0xBA, port & 0xFF, port >> 8, 0xB0, val, 0xEE])


def cell(row, col):
    ch = (row * 80 + col * 7) & 0xFF
    at = ((row + col) % 15 + 1) | (((row + 2 * col) % 8) << 4)
    if (at >> 4) == (at & 15):
        at ^= 0x08                               # keep foreground visible
    return ch, at & 0x7F                         # no blink


def word_out(port, ax):
    return bytes([0xBA, port & 0xFF, port >> 8, 0xB8, ax & 0xFF, ax >> 8, 0xEF])


def text_program(cga_setup, tail=b""):
    code = b""
    if cga_setup:
        code += out8(0x3D8, 0x21)
        for i, v in enumerate(CGA_MODE3):
            code += out8(0x3D4, i) + out8(0x3D5, v)
        code += out8(0x3D8, 0x29) + out8(0x3D9, 0x30)
        # cursor at offset 2000 (row 25): off screen
        code += out8(0x3D4, 0x0E) + out8(0x3D5, 0x07) + out8(0x3D4, 0x0F) + out8(0x3D5, 0xD0)
    else:
        code += bytes([0xB4, 0x02, 0xB7, 0x00, 0xBA, 0x00, 0x19, 0xCD, 0x10])  # cursor row 25
    # MOV AX,B800 ; MOV ES,AX ; then MOV word ES:[off],imm per cell
    code += bytes([0xB8, 0x00, 0xB8, 0x8E, 0xC0])
    for r in range(25):
        for c in range(80):
            ch, at = cell(r, c)
            off = 2 * (r * 80 + c)
            code += bytes([0x26, 0xC7, 0x06, off & 0xFF, off >> 8, ch, at])
    return code + tail + b"\xcd\x20"


def planar_program():
    code = bytes([0xB8, 0x00, 0xA0, 0x8E, 0xC0])  # ES = A000
    for p in range(4):
        code += out8(0x3C4, 0x02) + out8(0x3C5, 1 << p)
        # REP STOSB of a per-plane byte over 80*350 bytes
        val = [0x55, 0x33, 0x0F, 0xFF][p]
        code += bytes([0x31, 0xFF, 0xB9]) + (80 * 350).to_bytes(2, "little")
        code += bytes([0xB0, val, 0xF3, 0xAA])
    code += out8(0x3C4, 0x02) + out8(0x3C5, 0x0F)
    # plane 3 only, rows 100-149: 00h (a band without bit 3)
    code += out8(0x3C4, 0x02) + out8(0x3C5, 0x08)
    code += bytes([0xBF]) + (80 * 100).to_bytes(2, "little")
    code += bytes([0xB9]) + (80 * 50).to_bytes(2, "little") + bytes([0xB0, 0x00, 0xF3, 0xAA])
    code += out8(0x3C4, 0x02) + out8(0x3C5, 0x0F)
    return code + b"\xcd\x20"


def run(rom_path, work, name, code, mode, sw8="on"):
    com = os.path.join(work, name + ".com")
    with open(com, "wb") as f:
        f.write(code)
    frame = os.path.join(work, name + ".frame")
    log = os.path.join(work, name + ".log")
    cmd = [sys.executable, os.path.join(HERE, "rom_run.py"), rom_path, "--card", "full",
           "--dips", "9", "--monitor", "6", "--sw8", sw8, "--mode", mode, "--com", com,
           "--frame-out", frame, "--max", "50000000"]
    with open(log, "w") as f:
        r = subprocess.run(cmd, stdout=f, stderr=subprocess.PIPE, text=True)
    img = [bytes.fromhex(l.strip()) for l in open(frame)] if os.path.exists(frame) else []
    ati = {}
    for line in open(log):
        if " DAT 712 (" in line:
            i, v = (int(x) for x in line.split("(")[1].split(")")[0].split(","))
            ati[i] = v
    traps = sum(1 for l in open(log) if " TRAP " in l)
    return img, ati, traps, r.stderr


def table(rom, ati):
    ptr = ati.get(0x18, 0) << 8 | ati.get(0x19, 0)
    t = rom[ptr:ptr + 64]
    return ptr, {"cols": t[0], "rows": t[1] + 1, "ch": t[2], "seq1": t[5],
                 "pal": list(t[35:51]), "amode": t[35 + 0x10]}


def expected_text(rom, font, tb):
    w = 8 if tb["seq1"] & 1 else 9
    img = []
    for r in range(tb["rows"]):
        for sl in range(tb["ch"]):
            line = bytearray()
            for c in range(tb["cols"]):
                ch, at = cell(r, c)
                bits = rom[font + ch * 14 + sl]
                fg, bg = at & 15, (at >> 4) & 7 if tb["amode"] & 8 else at >> 4
                for j in range(w):
                    g = (bits >> (7 - j)) & 1 if j < 8 else 0
                    line.append(tb["pal"][fg if g else bg] & 0x3F)
            img.append(bytes(line))
    return img


def expected_planar(tb):
    bytes_ = [0x55, 0x33, 0x0F, 0xFF]
    img = []
    for y in range(350):
        pl = list(bytes_)
        if 100 <= y < 150:
            pl[3] = 0x00
        line = bytearray()
        for x in range(640):
            k = 7 - (x & 7)
            idx = sum(((pl[p] >> k) & 1) << p for p in range(4))
            line.append(tb["pal"][idx] & 0x3F)
        img.append(bytes(line))
    return img


def main():
    rom_path, work = sys.argv[1], sys.argv[2]
    os.makedirs(work, exist_ok=True)
    rom = open(rom_path, "rb").read()
    fails = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what, flush=True)
        if not ok:
            fails.append(what)

    def compare(img, exp, name):
        if len(img) != len(exp) or any(len(a) != len(b) for a, b in zip(img, exp)):
            check(False, f"{name}: displayed area {sorted(set(len(l) for l in img))} x "
                         f"{len(img)}, expected {len(exp[0])} x {len(exp)}")
            return
        bad = [(y, x) for y in range(len(exp)) for x in range(len(exp[0])) if img[y][x] != exp[y][x]]
        msg = f"{name}: {len(exp[0])} x {len(exp)} pixels equal the rebuilt image"
        if bad:
            y, x = bad[0]
            msg += f" ({len(bad)} differ; first line {y} dot {x}: {img[y][x]:02X} vs {exp[y][x]:02X})"
        check(not bad, msg)

    font = rom.find(GLYPH_A) - 0x41 * 14
    check(font >= 0 and rom[font + 0x20 * 14:font + 0x21 * 14] == bytes(14)
          and rom[font + 0xDB * 14:font + 0xDC * 14] == b"\xff" * 14,
          f"8x14 font located at {font:04X}h (space blank, DBh solid)")

    img_a, ati, traps, err = run(rom_path, work, "a_mode3", text_program(False), "3")
    ptr, tb = table(rom, ati)
    print(f"     A: table {ptr:04X}h {tb['cols']}x{tb['rows']}, char {tb['ch']}; {err.strip().splitlines()[-1]}")
    exp = expected_text(rom, font, tb)
    compare(img_a, exp, "A mode 3 text")

    img_b, ati_b, traps_b, err = run(rom_path, work, "b_cga", text_program(True), "3")
    print(f"     B: {traps_b} trapped writes; ATI 1Ah = {ati_b.get(0x1A, 0):02X}h")
    n_cga = 1 + 2 * len(CGA_MODE3) + 2 + 4                 # OUTs to 3Dxh in text_program(True)
    check(traps_b == n_cga and ati_b.get(0x1A) == 3,
          f"B: all {n_cga} CGA writes trapped (got {traps_b}), BIOS mode stays 3")
    compare(img_b, exp, "B CGA program, SoftSense on")

    img_c, ati_c, traps_c, err = run(rom_path, work, "c_cga_sw8off", text_program(True), "3", "off")
    check(traps_c == 0, f"C: SW8 OFF, no trapped writes (got {traps_c})")
    print(f"     C: {err.strip().splitlines()[-1]}")
    check(img_c != exp, f"C: SW8 OFF, the CGA timing reaches the EGA and the frame differs from A "
                        f"({len(img_c)} lines captured)")

    img_d, ati_d, traps_d, err = run(rom_path, work, "d_mode10", planar_program(), "10")
    ptr, tb = table(rom, ati_d)
    print(f"     D: table {ptr:04X}h; {err.strip().splitlines()[-1]}")
    compare(img_d, expected_planar(tb), "D mode 10h planar")

    img_e, _, traps_e, _ = run(rom_path, work, "e_word_lost", text_program(False, word_out(0x3D4, 0x010C)), "3")
    check(traps_e == 2, f"E: OUT 3D4h,AX=010Ch trapped as two FIFO entries (got {traps_e})")
    compare(img_e, exp, "E word OUT, data 01h <= 18h dropped by the ROM: frame equals A")
    img_f, _, traps_f, _ = run(rom_path, work, "f_word_replayed", text_program(False, word_out(0x3D4, 0x280C)), "3")
    ptr, tb = table(rom, ati)
    blank = [bytes([tb["pal"][0] & 0x3F]) * 640 for _ in range(350)]
    compare(img_f, blank, "F word OUT, data 28h replayed: start address 2800h, cleared buffer")

    print(f"{'FAIL' if fails else 'PASS'}: full-card frame checks ({len(fails)} failures)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
