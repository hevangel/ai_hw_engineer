#!/usr/bin/env python3
"""Generate directed and random bus traces for the ATI Graphics Solution.

usage: gen_tests.py OUTDIR [--seeds N]

CRTC tables: the ATI values are the MS.COM tables (spec section 9) and the
CGA/MDA values are the IBM PC BIOS VIDEO_PARMS tables.
"""
import argparse
import os
import random

# IBM PC BIOS VIDEO_PARMS.
BIOS_40 = [0x38, 0x28, 0x2D, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]
BIOS_80 = [0x71, 0x50, 0x5A, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]
BIOS_GFX = [0x38, 0x28, 0x2D, 0x0A, 0x7F, 0x06, 0x64, 0x70, 0x02, 0x01, 0x06, 0x07, 0, 0, 0, 0]
BIOS_MONO = [0x61, 0x50, 0x52, 0x0F, 0x19, 0x06, 0x19, 0x19, 0x02, 0x0D, 0x0B, 0x0C, 0, 0, 0, 0]
# ATI MS.COM tables (spec section 9).
MS_132_COLOR = [0xB5, 0x84, 0x97, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]
MS_ATI16 = [0x70, 0x50, 0x58, 0x0A, 0x40, 0x06, 0x32, 0x38, 0x02, 0x03, 0x06, 0x07, 0, 0, 0, 0]
MS_132X25 = [0x9A, 0x84, 0x88, 0x0F, 0x19, 0x06, 0x19, 0x19, 0x02, 0x0D, 0x06, 0x07, 0, 0, 0, 0]
MS_132X44 = [0x9A, 0x84, 0x88, 0x0F, 0x2D, 0x02, 0x2C, 0x2C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]
MS_HGC = [0x36, 0x2D, 0x2F, 0x07, 0x5B, 0x00, 0x57, 0x57, 0x02, 0x03, 0, 0, 0, 0, 0, 0]
MS_EMUL16 = [0x61, 0x50, 0x52, 0x08, 0x32, 0x06, 0x32, 0x32, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]


class Trace:
    def __init__(self, name):
        self.name = name
        self.lines = [f"# {name}"]

    def __call__(self, *words):
        self.lines.append(" ".join(words))

    def reset(self, mono_default=0, mono_monitor=0):
        self("RESET", str(mono_default), str(mono_monitor))

    def out(self, port, val):
        self("IOW", f"{port:03x}", f"{val & 0xFF:02x}")

    def crtc(self, base, table, start=0, cursor=None):
        regs = list(table)
        regs[12], regs[13] = start >> 8, start & 0xFF
        if cursor is not None:
            regs[14], regs[15] = cursor >> 8, cursor & 0xFF
        for i, v in enumerate(regs):
            self.out(base, i)
            self.out(base + 1, v)

    def mw(self, addr, val):
        self("MW", f"{addr:05x}", f"{val & 0xFF:02x}")

    def fill(self, addr, data):
        for i, v in enumerate(data):
            self.mw(addr + i, v)

    def dump(self, name, frames_before=1):
        if frames_before:
            self("FRAMES", str(frames_before))
        self("DUMP", name)

    def write(self, outdir):
        with open(os.path.join(outdir, self.name + ".trace"), "w") as f:
            f.write("\n".join(self.lines) + "\n")


def text_data(rng, n, attrs=None):
    out = []
    for _ in range(n):
        out.append(rng.randrange(256))
        out.append(rng.choice(attrs) if attrs else rng.randrange(256))
    return out


MDA_ATTRS = [0x00, 0x07, 0x0F, 0x01, 0x09, 0x70, 0x78, 0x87, 0x8F, 0x81, 0xF0, 0x08, 0x80, 0x88, 0x71, 0x17]


def directed(outdir, rng):
    tests = []

    # MDA text, blink on, cursor, line-drawing characters for the 9th column.
    t = Trace("mda_text")
    t.reset(1, 1)
    t.out(0x3BF, 0x00)
    t.out(0x3B8, 0x21)
    t.crtc(0x3B4, BIOS_MONO, cursor=0x0105)
    data = text_data(rng, 2000, MDA_ATTRS)
    for i in range(0, 64):   # force C0h-DFh and B0h-BFh codes in the first row
        data[2 * i] = 0xB0 + i
    t.fill(0xB0000, data)
    t.out(0x3B8, 0x29)
    t.dump("blink_on_cursor", 9)     # fields 9-15: cursor on, chars shown
    t.dump("blink_off", 8)           # fields 16+: blinking chars hidden
    t.out(0x3B8, 0x09)               # blink disabled
    t.dump("no_blink", 1)
    tests.append(t)

    # 132-column mono modes (ATI): 3BAh=48h with the MS.COM tables.
    for name, table in (("mono_132x25", MS_132X25), ("mono_132x44", MS_132X44)):
        t = Trace(name)
        t.reset(1, 1)
        t.out(0x3BA, 0x48)
        t.out(0x3BF, 0x00)
        t.crtc(0x3B4, table, start=0x10, cursor=0x30)
        t.fill(0xB0000, text_data(rng, 132 * 45 + 0x10, MDA_ATTRS))
        t.out(0x3B8, 0x29)
        t.dump("frame", 9)
        tests.append(t)

    # Hercules graphics, page 0 and page 1.
    for page, mode in ((0, 0x0A), (1, 0x8A)):
        t = Trace(f"hgc_page{page}")
        t.reset(1, 1)
        t.out(0x3BF, 0x03)
        t.out(0x3B8, mode & 0x7F)
        t.crtc(0x3B4, MS_HGC)
        base = 0xB8000 if page else 0xB0000
        for bank in range(4):
            t.fill(base + bank * 0x2000, [rng.randrange(256) for _ in range(90 * 87)])
        t.out(0x3B8, mode)
        t.dump("frame", 2)
        tests.append(t)

    # CGA text 80 and 40 columns, blink and background-intensity attributes.
    for name, table, mode in (("cga_text80", BIOS_80, 0x29), ("cga_text80_bgint", BIOS_80, 0x09),
                              ("cga_text40", BIOS_40, 0x28)):
        t = Trace(name)
        t.reset(0, 0)
        t.out(0x3D9, rng.randrange(16) | 0x30)
        t.crtc(0x3D4, table, start=0x20, cursor=0x45)
        t.fill(0xB8000, text_data(rng, 2100))
        t.out(0x3D8, mode)
        t.dump("cursor_on", 9)
        t.dump("blink_phase", 8)
        tests.append(t)

    # 132-column colour text (ATI: 3DFh=90h).
    t = Trace("color_132x25")
    t.reset(0, 0)
    t.out(0x3DF, 0x90)
    t.out(0x3D9, 0x01)
    t.crtc(0x3D4, MS_132_COLOR)
    t.fill(0xB8000, text_data(rng, 132 * 25))
    t.out(0x3D8, 0x2D)
    t.dump("frame", 9)
    tests.append(t)

    # CGA graphics: 320x200 in all three palettes, 640x200.
    for name, mode, sel in (("cga320_pal0", 0x0A, 0x01), ("cga320_pal1_int", 0x0A, 0x32),
                            ("cga320_bw", 0x0E, 0x03), ("cga640", 0x1E, 0x0E)):
        t = Trace(name)
        t.reset(0, 0)
        t.crtc(0x3D4, BIOS_GFX)
        t.out(0x3D9, sel)
        t.fill(0xB8000, [rng.randrange(256) for _ in range(0x2000 + 8000 - 0x2000 + 0x2000)])
        t.out(0x3D8, mode)
        t.dump("frame", 2)
        tests.append(t)

    # Plantronics 320x200x16 and 640x200x4, then plane swap on CPU writes.
    for name, ext, mode in (("pl320x16", 0x10, 0x0A), ("pl640x4", 0x20, 0x1A),
                            ("pl640x4_pal1", 0x20, 0x1A)):
        t = Trace(name)
        t.reset(0, 0)
        t.crtc(0x3D4, BIOS_GFX)
        t.out(0x3D8, mode & ~0x08)
        t.out(0x3DD, ext)
        t.out(0x3D9, 0x34 if name.endswith("pal1") else 0x02)
        t.fill(0xB8000, [rng.randrange(256) for _ in range(0x8000)])
        t.out(0x3D8, mode)
        t.dump("frame", 2)
        if ext == 0x10:
            t.out(0x3DD, 0x50)   # swap: CPU B8000h now reaches the second plane
            t.fill(0xB8000, [rng.randrange(256) for _ in range(0x1000)])
            t.out(0x3DD, 0x10)
            t.dump("after_swap_writes", 1)
        tests.append(t)

    # ATI 640x200x16, colour monitor (ATI GSDEMO1.C Color_640x200_16_colors).
    t = Trace("ati16_color")
    t.reset(0, 0)
    t.out(0x3D8, 0x02)
    t.out(0x3DD, 0x80)
    t.crtc(0x3D4, MS_ATI16)
    t.out(0x3D8, 0x0A)
    t.out(0x3D9, 0x30)
    t.fill(0xB0000, [rng.randrange(256) for _ in range(0x8000)])
    t.fill(0xB8000, [rng.randrange(256) for _ in range(0x8000)])
    t.dump("frame", 2)
    tests.append(t)

    # ATI 640x200x16 in emulation on a TTL monochrome monitor (GSDEMO1.C).
    t = Trace("ati16_emulation")
    t.reset(0, 1)
    t.out(0x3D8, 0x02)
    t.out(0x3DD, 0x80)
    t.out(0x3DF, 0xA2)
    t.crtc(0x3D4, MS_EMUL16)
    t.out(0x3D8, 0x0A)
    t.out(0x3D9, 0x30)
    t.out(0x3DF, 0xA0)
    t.fill(0xB0000, [rng.randrange(256) for _ in range(0x8000)])
    t.fill(0xB8000, [rng.randrange(256) for _ in range(0x8000)])
    t.dump("frame", 2)
    tests.append(t)

    # Bus decode: memory windows, mirrors, I/O read-back, personality switch.
    t = Trace("bus_decode")
    t.reset(0, 0)
    for a, v in ((0xB8000, 0x11), (0xBC000, 0x22), (0xB0000, 0x33), (0xA0000, 0x44), (0xC0000, 0x55)):
        t.mw(a, v)
    for a in (0xB8000, 0xBC000, 0xB0000, 0xA0000, 0xC0000, 0xBFFFF):
        t("MR", f"{a:05x}")
    t.out(0x3DD, 0x80)                        # ATI 16-colour windows
    t.mw(0xB0001, 0x66); t.mw(0xBC001, 0x77)
    for a in (0xB0001, 0xBC001, 0xB8001):
        t("MR", f"{a:05x}")
    t.out(0x3DD, 0x00)
    for i, v in ((14, 0x12), (15, 0x34), (12, 0x05), (16, 0x00)):
        t.out(0x3D4, i); t.out(0x3D5, v)
        t("IOR", "3d5")
    t("IOR", "3da"); t("IOR", "3ba"); t("IOR", "3b5"); t("IOR", "3dd")
    t.out(0x3DF, 0x40)                         # switch to monochrome mapping
    t("IOR", "3da"); t("IOR", "3ba")
    t.mw(0xB0010, 0x99); t.mw(0xB8010, 0xAA)   # B8000h not decoded until 3BFh[1]
    for a in (0xB0010, 0xB8010):
        t("MR", f"{a:05x}")
    t.out(0x3BF, 0x02)
    t.mw(0xB8010, 0xBB)
    t("MR", "b8010")
    t.out(0x3D4, 14); t("IOR", "3d5")         # colour ports ignored now
    t.out(0x3B4, 14); t("IOR", "3b5")
    t.out(0x3BA, 0x80)                         # back to colour mapping
    t("MR", "b8000"); t("IOR", "3da")
    tests.append(t)
    return tests


def random_tests(rng, seeds):
    tests = []
    kinds = ["mda", "m132", "hgc", "text80", "text40", "c132", "cga320", "cga640",
             "pl320", "pl640", "ati16", "emul16"]
    for s in range(seeds):
        r = random.Random(rng.randrange(1 << 30))
        kind = kinds[s % len(kinds)]
        t = Trace(f"rand_{s:03d}_{kind}")
        start = r.randrange(0, 0x200) & ~1
        cursor = start + r.randrange(0, 1500)
        if kind in ("mda", "m132", "hgc"):
            t.reset(1, r.randrange(2))
            if kind == "m132":
                t.out(0x3BA, 0x48)
            t.out(0x3BF, 0x03 if kind == "hgc" else r.choice((0, 1, 2)))
            table = {"mda": BIOS_MONO, "m132": r.choice((MS_132X25, MS_132X44)), "hgc": MS_HGC}[kind]
            t.crtc(0x3B4, table, start=start, cursor=cursor)
            t.fill(0xB0000, [r.randrange(256) for _ in range(0x2000)] if kind != "hgc"
                   else [r.randrange(256) for _ in range(0x8000)])
            mode = (0x0A | (r.randrange(2) << 7)) if kind == "hgc" else r.choice((0x09, 0x29, 0x08))
            if kind == "hgc" and mode & 0x80:
                t.fill(0xB8000, [r.randrange(256) for _ in range(0x8000)])
            t.out(0x3B8, mode)
        else:
            t.reset(0, 1 if kind == "emul16" else 0)
            if kind == "c132":
                t.out(0x3DF, 0x90)
            sel = r.randrange(64)
            t.out(0x3D9, sel)
            table = {"text80": BIOS_80, "text40": BIOS_40, "c132": MS_132_COLOR,
                     "ati16": MS_ATI16, "emul16": MS_EMUL16}.get(kind, BIOS_GFX)
            mode = {"text80": r.choice((0x29, 0x09, 0x2D)), "text40": r.choice((0x28, 0x08, 0x2C)),
                    "c132": 0x29, "cga320": r.choice((0x0A, 0x0E)), "cga640": 0x1E,
                    "pl320": 0x0A, "pl640": r.choice((0x1A, 0x1E)), "ati16": 0x0A, "emul16": 0x0A}[kind]
            ext = {"pl320": 0x10, "pl640": 0x20, "ati16": 0x80, "emul16": 0x80}.get(kind, 0)
            t.out(0x3D8, 0x02 if ext else 0x00)
            t.out(0x3DD, ext | (r.randrange(2) << 6 if kind.startswith("pl") else 0))
            if kind == "emul16":
                t.out(0x3DF, 0xA2)
            t.crtc(0x3D4, table, start=start if ext != 0x80 else 0, cursor=cursor)
            if kind == "emul16":
                t.out(0x3DF, 0xA0)
            if ext == 0x80:
                t.fill(0xB0000, [r.randrange(256) for _ in range(0x8000)])
            t.fill(0xB8000, [r.randrange(256) for _ in range(0x8000 if ext else 0x4000)])
            t.out(0x3D8, mode)
        t.dump("frame", r.randrange(1, 20))
        tests.append(t)
    return tests


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("outdir")
    ap.add_argument("--seeds", type=int, default=24)
    ap.add_argument("--seed", type=int, default=516)
    args = ap.parse_args()
    os.makedirs(args.outdir, exist_ok=True)
    rng = random.Random(args.seed)
    tests = directed(args.outdir, rng) + random_tests(rng, args.seeds)
    for t in tests:
        t.write(args.outdir)
    print(f"generated {len(tests)} traces in {args.outdir}")


if __name__ == "__main__":
    main()
