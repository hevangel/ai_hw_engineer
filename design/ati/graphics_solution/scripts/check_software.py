#!/usr/bin/env python3
"""Check RTL frames produced by ATI's own DOS software against expectations
taken from that software's source and documentation, not from the model.

usage: check_software.py OUTROOT

GSDEMO1 (ATI GSDEMO1.C, 14 Apr 1986):
  Fill_box(from_row, from_col, to_row, to_col, colour) draws 16 bands of 10
  rows each (rows 21-180) in colour order 0,2,4,6,8,A,C,E,1,3,5,7,9,B,D,F,
  over columns 21..40+580 (30 overlapping boxes, 20 apart). Colour bits:
  RED=08h GREEN=04h BLUE=02h HI_INTENSITY=01h, so colour c must reach the
  connector as I=c[0], R=c[3], G=c[2], B=c[1]. Everything else was cleared
  to 0. In emulation the 200 rows are each shown twice (400 lines, S2a
  CRTC table R9=7 with 4 banks).
  After the second key, Text_mode() selects 80x25 text and fills the buffer
  with ' ' attribute 07h: only the CRTC cursor (R10=6, R11=7, address 0) may
  light pixels.
MultiSwitch (MS.COM): the frame after each keyword has the geometry of the
  mode named in the ATI manual (S1 chapter 3).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gs_model import read_frame  # noqa: E402

BAND_COLOURS = [0x0, 0x2, 0x4, 0x6, 0x8, 0xA, 0xC, 0xE, 0x1, 0x3, 0x5, 0x7, 0x9, 0xB, 0xD, 0xF]


def active_image(dots):
    lines, cur, prev_hs = [], [], False
    # Split at hsync rising edges, keep only the active dots of each line.
    for d in dots:
        hs = bool(d & 0x40)
        if hs and not prev_hs:
            if cur:
                lines.append(cur)
            cur = []
        prev_hs = hs
        if d & 0x20:
            cur.append(d & 0xF)
    if cur:
        lines.append(cur)
    return [ln for ln in lines if ln]


def gsdemo_expected(x, y):
    if 21 <= y <= 180 and 21 <= x <= 620:
        c = BAND_COLOURS[(y - 21) // 10]
        return ((c & 1) << 3) | (((c >> 3) & 1) << 2) | (((c >> 2) & 1) << 1) | ((c >> 1) & 1)
    return 0


def check_gsdemo(outdir, doubled):
    errs = []
    _, _, dots = read_frame(os.path.join(outdir, "boxes.frame"))
    img = active_image(dots)
    want_h = 400 if doubled else 200
    if len(img) != want_h or any(len(r) != 640 for r in img):
        return [f"boxes: active area {len(img[0]) if img else 0}x{len(img)}, expected 640x{want_h}"]
    for ln, row in enumerate(img):
        y = ln // 2 if doubled else ln
        for x, got in enumerate(row):
            if got != gsdemo_expected(x, y):
                return [f"boxes: pixel ({x},{y}) line {ln} = {got:x}, GSDEMO1.C draws {gsdemo_expected(x, y):x}"]
    # Named colour bits: band 4 (rows 61-70) is RED = 08h, which must drive R
    # alone; band 8 (rows 101-110) is HI_INTENSITY = 01h, I alone.
    k = 2 if doubled else 1
    if img[65 * k][100] != 0b0100:
        errs.append("boxes: RED band does not drive R alone")
    if img[105 * k][100] != 0b1000:
        errs.append("boxes: HI_INTENSITY band does not drive I alone")
    _, _, dots = read_frame(os.path.join(outdir, "text.frame"))
    timg = active_image(dots)
    if len(timg) != 200 or len(timg[0]) != 640:
        errs.append(f"text: active area {len(timg[0]) if timg else 0}x{len(timg)}, expected 640x200")
    else:
        for y, row in enumerate(timg):
            for x, got in enumerate(row):
                cursor = x < 8 and y in (6, 7)
                if got and not (cursor and got == 7):
                    return errs + [f"text: unexpected pixel ({x},{y}) = {got:x}"]
    return errs


MS_EXPECT = {
    # keyword: (model mode, active width, active height)
    "C80": ("text80", 640, 200),
    "C132": ("text80", 1056, 200),
    "MT": ("mda", 720, 350),
    "MG1": ("mda", 720, 350),
    "MG2": ("mda", 720, 350),
}


def check_ms(outdir, keyword):
    log = open(os.path.join(outdir, "check.log")).read()
    mode, w, h = MS_EXPECT[keyword]
    want = f"DUMP after: {mode} {w}x{h} "
    if want not in log:
        return [f"MS {keyword}: expected '{want.strip()}' in model check: {log.strip()}"]
    return []


def main():
    root = sys.argv[1]
    failures = []
    for name in sorted(os.listdir(root)):
        out = os.path.join(root, name)
        if not os.path.isdir(out):
            continue
        if name.startswith("gsdemo"):
            errs = check_gsdemo(out, doubled=name.endswith("emul"))
        elif name.startswith("ms_"):
            errs = check_ms(out, name.split("_")[1])
        else:
            continue
        for e in errs:
            failures.append(f"{name}: {e}")
        print(f"{'FAIL' if errs else 'ok  '} {name}")
    if failures:
        print("\n".join(failures))
        sys.exit(1)


if __name__ == "__main__":
    main()
