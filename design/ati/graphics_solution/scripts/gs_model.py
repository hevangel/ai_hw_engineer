#!/usr/bin/env python3
"""Reference model and checker for the ATI Graphics Solution RTL.

usage: gs_model.py TRACE RTL_OUTDIR --font FONT.bin [--coverage FILE]

The model replays the same bus trace as tb/gs_tb.cpp, but it renders each
expected frame as a whole picture straight from the register state and
display memory. It never models the RTL's character pipeline, so the two
implementations share only the specification (spec.md section 4) and its
sources: IBM/Hercules/Plantronics behaviour from T2-T4 and the ATI
640x200x16 layout from ATI's GSDEMO1.C.

For every DUMP it checks the RTL frame for:
  * line period, hsync position and width, lines per frame, vsync length;
  * the active picture, dot for dot, including blink and cursor;
  * the border/blanking colour outside the active area;
  * mono_video == (rgbi != 0) on every dot.
Every read in the trace is compared with the model's value (status reads
are checked only for their constant bits).
"""
import argparse
import sys

COLOR_MAP, MONO_MAP, EMULATION, C132_COLOR, C132_MONO = 7, 6, 5, 4, 3


def bit(v, n):
    return (v >> n) & 1


VARIANTS = {"gs": 0, "plus": 1, "gssc": 2}   # CW16800-A, CW16800-B, 18700


class Card:
    def __init__(self, font, variant=0):
        self.font = font
        self.variant = variant
        self.vram = bytearray(65536)
        self.reset(0, 0)

    def reset(self, mono_default, mono_monitor):
        self.ctl = 0x40 if mono_default else (0xA0 if mono_monitor else 0x80)
        self.r = [0] * 18
        self.idx = 0
        self.m3b8 = self.m3bf = self.m3d8 = self.m3d9 = self.m3dd = 0

    # -- personality ------------------------------------------------------
    @property
    def mono(self):
        return bit(self.ctl, MONO_MAP) == 1

    def mode(self):
        if self.mono:
            return "hgc" if (bit(self.m3b8, 1) and bit(self.m3bf, 0)) else "mda"
        if bit(self.m3d8, 1):
            if bit(self.m3dd, 7):
                return "ati16"
            if bit(self.m3dd, 4):
                return "pl320"
            if bit(self.m3dd, 5):
                return "pl640"
            return "cga640" if bit(self.m3d8, 4) else "cga320"
        if bit(self.m3d8, 0) or bit(self.ctl, C132_COLOR):
            return "text80"
        return "text40"

    def char_width(self):
        m = self.mode()
        if m == "mda":
            return 8 if bit(self.ctl, C132_MONO) else 9
        return 8 if m in ("text80", "ati16") else 16

    def clk_sel(self):
        if bit(self.ctl, C132_MONO if self.mono else C132_COLOR):
            return 2
        return 1 if (self.mono or bit(self.ctl, EMULATION)) else 0

    # -- bus ----------------------------------------------------------------
    def io_decoded(self, port):
        lo = port & 0xF
        if self.mono:
            return (port >> 4) == 0x3B and (lo <= 8 or lo in (0xA, 0xF))
        return (port >> 4) == 0x3D and (lo <= 0xA or lo in (0xD, 0xF))

    CRTC_MASK = [0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 0x1F, 0x7F, 0x7F,
                 0x03, 0x1F, 0x7F, 0x1F, 0x3F, 0xFF, 0x3F, 0xFF]

    def io_write(self, port, val):
        if not self.io_decoded(port):
            return
        lo = port & 0xF
        if lo < 8:
            if lo & 1 == 0:
                self.idx = val & 0x1F
            elif self.idx < 16:
                self.r[self.idx] = val & self.CRTC_MASK[self.idx]
            return
        if self.mono:
            if lo == 0x8:
                self.m3b8 = val
            elif lo == 0xA:
                self.ctl = val
            elif lo == 0xF:
                self.m3bf = val
        else:
            if lo == 0x8:
                self.m3d8 = val
            elif lo == 0x9:
                self.m3d9 = val
            elif lo == 0xD:
                # The CW16800-A has no Plantronics controls (spec A9, 1.1).
                self.m3dd = val & 0x8F if self.variant == 0 else val
            elif lo == 0xF:
                self.ctl = val

    def io_read(self, port):
        """Return (value, mask of bits that must match)."""
        if not self.io_decoded(port):
            return 0xFF, 0xFF
        lo = port & 0xF
        if lo < 8 and lo & 1:
            return (self.r[self.idx] if self.idx in (14, 15) else 0), 0xFF
        if lo == 0xA:
            return (0x00, 0x76) if self.mono else (0xF4, 0xF6)
        return 0xFF, 0xFF

    def vram_offset(self, addr):
        """CPU address -> VRAM offset, or None when not decoded (spec 4.1)."""
        win = addr >> 15
        a = addr & 0x7FFF
        if self.mono:
            if win == 0x16:
                return a
            if win == 0x17 and bit(self.m3bf, 1):
                return 0x8000 | a
            return None
        if win == 0x16:
            return a if bit(self.m3dd, 7) else None
        if win == 0x17:
            if bit(self.m3dd, 7):
                return 0x8000 | a
            if (self.m3dd & 0x30) and bit(self.m3d8, 1):
                return 0x8000 | (a ^ (0x4000 if bit(self.m3dd, 6) else 0))
            return 0x8000 | (a & 0x3FFF)
        return None

    # -- rendering ----------------------------------------------------------
    def glyph_row(self, ch, line, mda_font):
        if mda_font:
            if line < 8:
                return self.font[ch * 8 + line]
            if line < 14:
                return self.font[0x800 + ch * 8 + line - 8]
            return 0
        return self.font[0x1800 + ch * 8 + (line & 7)]

    def border(self):
        if self.mono or not bit(self.m3d8, 3):
            return 0
        if self.mode() in ("text80", "text40", "cga320", "pl320"):
            return self.m3d9 & 0xF
        return 0

    def palette(self, idx):
        if idx == 0:
            return self.m3d9 & 0xF
        if bit(self.m3d8, 2):
            base = (3, 4, 7)[idx - 1]
        elif bit(self.m3d9, 5):
            base = (3, 5, 7)[idx - 1]
        else:
            base = (2, 4, 6)[idx - 1]
        return (bit(self.m3d9, 4) << 3) | base

    def char_pixels(self, ma, line, field, w):
        """Colours of the w dots of the character at refresh address ma."""
        m = self.mode()
        v = self.vram
        r = self.r
        cursor_addr = (r[14] << 8) | r[15]
        blink_mode = r[10] >> 5
        crtc_blink = (True, False, bool(field & 8), bool(field & 16))[blink_mode]
        cursor = (ma == cursor_addr and (r[10] & 31) <= line <= r[11]
                  and crtc_blink and bool(field & 8))
        char_blink = bool(field & 16)
        if m in ("mda", "hgc"):
            if not bit(self.m3b8, 3):
                return [0] * w
            if m == "hgc":
                page = 0x8000 if (bit(self.m3b8, 7) and bit(self.m3bf, 1)) else 0
                base = page + (line & 3) * 0x2000 + ((ma * 2) & 0x1FFF)
                word = (v[base] << 8) | v[base + 1]
                return [7 if word & (0x8000 >> x) else 0 for x in range(16)]
            off = (ma * 2) & 0x7FFF
            ch, at = v[off], v[off + 1]
            row = self.glyph_row(ch, line, r[9] >= 8)
            dots = [(row >> (7 - x)) & 1 for x in range(8)]
            if w == 9:
                dots.append(row & 1 if 0xC0 <= ch <= 0xDF else 0)
            ul = (at & 0x77) == 0x01 and line == 12
            hide = bit(self.m3b8, 5) and bit(at, 7) and char_blink
            out = []
            for d in dots:
                shape = (d or ul) and not hide
                if (at & 0x77) == 0x00:
                    on, inten = cursor, 0
                elif (at & 0x77) == 0x70:
                    on, inten = cursor or not shape, 0
                else:
                    on, inten = shape or cursor, bit(at, 3)
                out.append((inten << 3 | 7) if on else 0)
            return out
        if not bit(self.m3d8, 3):
            return [0] * w
        if m in ("text80", "text40"):
            off = 0x8000 | ((ma * 2) & 0x3FFF)
            ch, at = v[off], v[off + 1]
            row = self.glyph_row(ch, line, False)
            fg = at & 0xF
            bg = (at >> 4) & (7 if bit(self.m3d8, 5) else 0xF)
            hide = bit(self.m3d8, 5) and bit(at, 7) and char_blink
            scale = 2 if m == "text40" else 1
            return [fg if ((((row >> (7 - x // scale)) & 1) and not hide) or cursor) else bg
                    for x in range(w)]
        if m == "ati16":
            bank = (line >> 1) & 3 if bit(self.ctl, EMULATION) else line & 3
            off = bank * 0x2000 + ((ma * 2) & 0x1FFF)
            pa = (v[off] << 8) | v[off + 1]
            pb = (v[0x8000 + off] << 8) | v[0x8000 + off + 1]
            out = []
            for x in range(8):
                sh = 14 - 2 * x
                a2, b2 = (pa >> sh) & 3, (pb >> sh) & 3
                out.append(((b2 & 1) << 3) | (a2 << 1) | (b2 >> 1))
            return out
        off = (line & 1) * 0x2000 + ((ma * 2) & 0x1FFF)
        pa = (v[0x8000 + off] << 8) | v[0x8000 + off + 1]
        pb = (v[0xC000 + off] << 8) | v[0xC000 + off + 1]
        out = []
        for x in range(16):
            if m in ("cga640", "pl640"):
                a1 = (pa >> (15 - x)) & 1
                if m == "cga640":
                    out.append(self.m3d9 & 0xF if a1 else 0)
                else:
                    out.append(self.palette(a1 | ((pb >> (15 - x)) & 1) << 1))
            else:
                sh = 14 - 2 * (x // 2)
                a2, b2 = (pa >> sh) & 3, (pb >> sh) & 3
                if m == "cga320":
                    out.append(self.palette(a2))
                else:
                    out.append(((b2 & 1) << 3) | (a2 << 1) | (b2 >> 1))
        return out

    def expected_frame(self, field):
        r = self.r
        w = self.char_width()
        rows_per_char = r[9] + 1
        vis_rows = min(r[6], r[4] + 1)
        vis_chars = min(r[1], r[0] + 1)
        hs_width = (r[3] & 15) or 16
        start = (r[12] << 8) | r[13]
        image = []
        for crow in range(vis_rows):
            for line in range(rows_per_char):
                pixels = []
                for c in range(vis_chars):
                    ma = (start + crow * r[1] + c) & 0x3FFF
                    pixels += self.char_pixels(ma, line, field, w)
                image.append(pixels)
        return {
            "line_dots": (r[0] + 1) * w,
            "hsync_start": r[2] * w,
            "hsync_dots": hs_width * w,
            "frame_lines": (r[4] + 1) * rows_per_char + r[5],
            "vsync_lines": 16,
            "image": image,
            "border": self.border(),
            "clk_sel": self.clk_sel(),
            "mode": self.mode(),
        }


def read_frame(path):
    with open(path, "rb") as f:
        header = f.readline().split()
        dots = f.read()
    return int(header[1]), int(header[2]), dots


def check_frame(name, exp, field, clk_sel, dots):
    errs = []
    ld = exp["line_dots"]
    if clk_sel != exp["clk_sel"]:
        errs.append(f"clk_sel {clk_sel} != {exp['clk_sel']}")
    if len(dots) != ld * exp["frame_lines"]:
        errs.append(f"frame length {len(dots)} dots != {ld} x {exp['frame_lines']}")
        return errs
    image = []
    for ln in range(exp["frame_lines"]):
        line = dots[ln * ld:(ln + 1) * ld]
        hs = [i for i, d in enumerate(line) if d & 0x40]
        if hs != list(range(exp["hsync_start"], exp["hsync_start"] + exp["hsync_dots"])):
            errs.append(f"line {ln}: hsync dots {hs[:1]}..{hs[-1:]} ({len(hs)})")
            break
        want_vs = ln < exp["vsync_lines"]
        if any(bool(d & 0x80) != want_vs for d in line):
            errs.append(f"line {ln}: vsync should be {int(want_vs)}")
            break
        active = [d & 0xF for d in line if d & 0x20]
        for d in line:
            if bool(d & 0x10) != bool(d & 0xF):
                errs.append(f"line {ln}: mono_video disagrees with rgbi")
                break
            if not d & 0x20 and (d & 0xF) != exp["border"]:
                errs.append(f"line {ln}: border {d & 0xF:x} != {exp['border']:x}")
                break
        if active:
            first = next(i for i, d in enumerate(line) if d & 0x20)
            if first != 0 or len(active) != sum(1 for d in line if d & 0x20):
                errs.append(f"line {ln}: active area does not start at dot 0")
            image.append(active)
        if errs:
            break
    if not errs:
        if len(image) != len(exp["image"]):
            errs.append(f"active lines {len(image)} != {len(exp['image'])}")
        else:
            for y, (got, want) in enumerate(zip(image, exp["image"])):
                if got != want:
                    x = next((i for i, (g, e) in enumerate(zip(got, want)) if g != e),
                             min(len(got), len(want)))
                    errs.append(f"pixel ({x},{y}): rtl {got[x:x+8]} model {want[x:x+8]}"
                                f" (widths {len(got)}/{len(want)})")
                    break
    return errs


def parse_hex(tok):
    return int(tok, 16)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("outdir")
    ap.add_argument("--font", required=True)
    ap.add_argument("--coverage")
    ap.add_argument("--variant", choices=sorted(VARIANTS), default="gs")
    ap.add_argument("--save-image", action="append", default=[],
                    help="NAME=PATH.ppm: write the model image of a DUMP")
    args = ap.parse_args()
    card = Card(open(args.font, "rb").read(), VARIANTS[args.variant])
    save = dict(s.split("=", 1) for s in args.save_image)

    reads = open(f"{args.outdir}/reads.log").read().split("\n")
    read_i = 0
    failures = 0
    modes = set()
    for lineno, raw in enumerate(open(args.trace), 1):
        tok = raw.split()
        if not tok or tok[0].startswith("#"):
            continue
        op = tok[0]
        if op == "RESET":
            card.reset(int(tok[1]), int(tok[2]))
        elif op == "IOW":
            card.io_write(parse_hex(tok[1]), parse_hex(tok[2]))
        elif op in ("MW", "FILL"):
            a = parse_hex(tok[1])
            n, v = (1, parse_hex(tok[2])) if op == "MW" else (parse_hex(tok[2]), parse_hex(tok[3]))
            for i in range(n):
                off = card.vram_offset(a + i)
                if off is not None:
                    card.vram[off] = v
        elif op in ("IOR", "MR"):
            got = reads[read_i].split()
            read_i += 1
            if op == "IOR":
                want, mask = card.io_read(parse_hex(tok[1]))
            else:
                off = card.vram_offset(parse_hex(tok[1]))
                want, mask = (0xFF, 0xFF) if off is None else (card.vram[off], 0xFF)
            if got[0] != op or parse_hex(got[1]) != parse_hex(tok[1]) \
                    or (parse_hex(got[2]) ^ want) & mask:
                print(f"FAIL {args.trace}:{lineno} {raw.strip()}: rtl {' '.join(got)} model {want:02x}/{mask:02x}")
                failures += 1
        elif op == "DUMP":
            name = tok[1]
            field, clk_sel, dots = read_frame(f"{args.outdir}/{name}.frame")
            exp = card.expected_frame(field)
            modes.add(exp["mode"])
            errs = check_frame(name, exp, field, clk_sel, dots)
            if name in save:
                write_ppm(save[name], exp["image"])
            if errs:
                failures += 1
                print(f"FAIL {args.trace}:{lineno} DUMP {name} ({exp['mode']}): " + "; ".join(errs))
            else:
                print(f"ok   DUMP {name}: {exp['mode']} {len(exp['image'][0]) if exp['image'] else 0}"
                      f"x{len(exp['image'])} line={exp['line_dots']} lines={exp['frame_lines']} field={field}")
        elif op == "FRAMES":
            pass
        else:
            sys.exit(f"{args.trace}:{lineno}: unknown command {op}")
    if args.coverage:
        with open(args.coverage, "a") as f:
            for m in sorted(modes):
                f.write(m + "\n")
    if failures:
        sys.exit(f"{failures} mismatch(es) in {args.trace}")


# IRGB to an approximate RGB for viewing (CGA brown at colour 6).
def irgb_rgb(c):
    if c == 6:
        return (0xAA, 0x55, 0x00)
    lo = 0x55 if c & 8 else 0
    return tuple(lo + (0xAA if c & m else 0) for m in (4, 2, 1))


def write_ppm(path, image):
    h = len(image)
    w = len(image[0]) if h else 0
    with open(path, "wb") as f:
        f.write(f"P6 {w} {h} 255\n".encode())
        for row in image:
            f.write(bytes(v for c in row for v in irgb_rgb(c)))


if __name__ == "__main__":
    main()
